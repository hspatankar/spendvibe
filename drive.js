/**
 * Google Drive v3 OAuth 2.0 helper for syncing Daily_Expenses.xlsx.
 * Uses Google Identity Services (GIS) with the minimal `drive.file` scope.
 * Access tokens stay strictly in memory; only non-secret config is stored locally.
 */
(function () {
  const SCOPE = "https://www.googleapis.com/auth/drive.file";
  const XLSX_MIME = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
  const FOLDER_MIME = "application/vnd.google-apps.folder";
  const STORAGE_KEY = "spendvibe_drive_cfg_v1";

  function escapeQuery(val) {
    return String(val).replace(/\\/g, "\\\\").replace(/'/g, "\\'");
  }

  function loadCfg() {
    try {
      const raw = localStorage.getItem(STORAGE_KEY);
      return raw ? JSON.parse(raw) : {};
    } catch {
      return {};
    }
  }

  function saveCfg(patch) {
    const next = { ...loadCfg(), ...patch };
    localStorage.setItem(STORAGE_KEY, JSON.stringify(next));
    return next;
  }

  class DriveSync {
    constructor() {
      const cfg = loadCfg();
      this.clientId = cfg.clientId || "";
      this.fileId = cfg.fileId || "";
      this.folderId = cfg.folderId || "";
      this.webViewLink = cfg.webViewLink || "";
      this.lastSyncedAt = cfg.lastSyncedAt || "";
      this.accountEmail = cfg.accountEmail || "";
      this.accessToken = "";
      this.tokenExpiry = 0;
      this.tokenClient = null;
    }

    isConfigured() {
      return Boolean(this.clientId && this.clientId.trim().endsWith(".googleusercontent.com"));
    }

    isConnected() {
      return Boolean(this.accessToken && Date.now() < this.tokenExpiry - 30_000);
    }

    setClientId(clientId) {
      this.clientId = (clientId || "").trim();
      saveCfg({ clientId: this.clientId });
      this.tokenClient = null;
    }

    disconnect() {
      if (this.accessToken && window.google?.accounts?.oauth2?.revoke) {
        try {
          window.google.accounts.oauth2.revoke(this.accessToken);
        } catch {
          // ignore revoke error
        }
      }
      this.accessToken = "";
      this.tokenExpiry = 0;
      this.fileId = "";
      this.folderId = "";
      this.webViewLink = "";
      this.accountEmail = "";
      this.lastSyncedAt = "";
      saveCfg({
        fileId: "",
        folderId: "",
        webViewLink: "",
        accountEmail: "",
        lastSyncedAt: "",
      });
    }

    async requestToken({ interactive = true } = {}) {
      if (!this.isConfigured()) {
        throw new Error("Please paste a valid Google OAuth 2.0 Client ID first.");
      }
      if (this.isConnected()) return this.accessToken;
      if (!window.google?.accounts?.oauth2?.initTokenClient) {
        throw new Error("Google Identity Services script did not load. Check your internet connection and reload.");
      }

      return new Promise((resolve, reject) => {
        const client = window.google.accounts.oauth2.initTokenClient({
          client_id: this.clientId,
          scope: SCOPE,
          callback: (resp) => {
            if (resp.error) {
              reject(new Error(resp.error_description || resp.error));
              return;
            }
            this.accessToken = resp.access_token;
            const expiresIn = Number(resp.expires_in || 3600);
            this.tokenExpiry = Date.now() + expiresIn * 1000;
            this.fetchAccountInfo().catch(() => {});
            resolve(this.accessToken);
          },
          error_callback: (err) => {
            reject(new Error(err?.message || "Google sign-in popup was closed or blocked."));
          },
        });
        this.tokenClient = client;
        client.requestAccessToken({ prompt: interactive ? "consent" : "" });
      });
    }

    async fetchJson(url, options = {}) {
      const token = await this.requestToken({ interactive: false }).catch(() => {
        throw new Error("Google Drive session expired. Click 'Connect Google Drive' to reconnect.");
      });
      const res = await fetch(url, {
        ...options,
        headers: {
          Authorization: `Bearer ${token}`,
          ...(options.headers || {}),
        },
      });
      if (!res.ok) {
        const errText = await res.text().catch(() => "");
        let msg = `Drive API error (${res.status})`;
        try {
          const parsed = JSON.parse(errText);
          msg = parsed?.error?.message || msg;
        } catch {
          if (errText) msg = errText.slice(0, 180);
        }
        throw new Error(msg);
      }
      return res.json();
    }

    async fetchAccountInfo() {
      const info = await this.fetchJson("https://www.googleapis.com/drive/v3/about?fields=user(emailAddress,displayName)");
      this.accountEmail = info?.user?.emailAddress || info?.user?.displayName || "";
      saveCfg({ accountEmail: this.accountEmail });
      return this.accountEmail;
    }

    async ensureFolder(folderName) {
      const clean = (folderName || "").trim();
      if (!clean) return "";
      if (this.folderId) {
        try {
          const existing = await this.fetchJson(
            `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(this.folderId)}?fields=id,name,trashed`
          );
          if (existing?.id && !existing.trashed && existing.name === clean) {
            return existing.id;
          }
        } catch {
          this.folderId = "";
        }
      }
      const q = encodeURIComponent(`mimeType='${FOLDER_MIME}' and name='${escapeQuery(clean)}' and trashed=false`);
      const list = await this.fetchJson(`https://www.googleapis.com/drive/v3/files?q=${q}&fields=files(id,name)&pageSize=5`);
      if (list.files && list.files.length > 0) {
        this.folderId = list.files[0].id;
        saveCfg({ folderId: this.folderId });
        return this.folderId;
      }
      const created = await this.fetchJson("https://www.googleapis.com/drive/v3/files?fields=id,name", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ name: clean, mimeType: FOLDER_MIME }),
      });
      this.folderId = created.id;
      saveCfg({ folderId: this.folderId });
      return this.folderId;
    }

    async findWorkbookFile(fileName, folderId) {
      const cleanName = ensureXlsxExt(fileName);
      if (this.fileId) {
        try {
          const meta = await this.fetchJson(
            `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(this.fileId)}?fields=id,name,webViewLink,trashed`
          );
          if (meta?.id && !meta.trashed) {
            this.webViewLink = meta.webViewLink || this.webViewLink;
            saveCfg({ webViewLink: this.webViewLink });
            return meta;
          }
        } catch {
          this.fileId = "";
        }
      }
      const parentClause = folderId ? ` and '${escapeQuery(folderId)}' in parents` : "";
      const q = encodeURIComponent(`name='${escapeQuery(cleanName)}' and trashed=false${parentClause}`);
      const list = await this.fetchJson(
        `https://www.googleapis.com/drive/v3/files?q=${q}&fields=files(id,name,webViewLink,modifiedTime)&pageSize=5`
      );
      if (list.files && list.files.length > 0) {
        const file = list.files[0];
        this.fileId = file.id;
        this.webViewLink = file.webViewLink || "";
        saveCfg({ fileId: this.fileId, webViewLink: this.webViewLink });
        return file;
      }
      return null;
    }

    async uploadXlsx(blob, fileName, folderName) {
      const cleanName = ensureXlsxExt(fileName);
      const token = await this.requestToken({ interactive: false });
      const folderId = await this.ensureFolder(folderName);
      const existing = await this.findWorkbookFile(cleanName, folderId);

      if (existing?.id) {
        const res = await fetch(
          `https://www.googleapis.com/upload/drive/v3/files/${encodeURIComponent(existing.id)}?uploadType=media&fields=id,name,webViewLink,modifiedTime`,
          {
            method: "PATCH",
            headers: {
              Authorization: `Bearer ${token}`,
              "Content-Type": XLSX_MIME,
            },
            body: blob,
          }
        );
        if (!res.ok) {
          throw new Error(`Failed to update Drive file (${res.status}).`);
        }
        const meta = await res.json();
        this.fileId = meta.id;
        this.webViewLink = meta.webViewLink || `https://drive.google.com/file/d/${meta.id}/view`;
        this.lastSyncedAt = new Date().toISOString();
        saveCfg({
          fileId: this.fileId,
          webViewLink: this.webViewLink,
          lastSyncedAt: this.lastSyncedAt,
        });
        return meta;
      }

      const metadata = { name: cleanName, mimeType: XLSX_MIME };
      if (folderId) metadata.parents = [folderId];

      const boundary = "spendvibe_boundary_" + Math.random().toString(36).slice(2);
      const metaPart = JSON.stringify(metadata);
      const body = new Blob(
        [
          `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${metaPart}\r\n`,
          `--${boundary}\r\nContent-Type: ${XLSX_MIME}\r\n\r\n`,
          blob,
          `\r\n--${boundary}--`,
        ],
        { type: `multipart/related; boundary=${boundary}` }
      );

      const res = await fetch(
        "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name,webViewLink,modifiedTime",
        {
          method: "POST",
          headers: { Authorization: `Bearer ${token}` },
          body,
        }
      );
      if (!res.ok) {
        throw new Error(`Failed to create Drive file (${res.status}).`);
      }
      const meta = await res.json();
      this.fileId = meta.id;
      this.webViewLink = meta.webViewLink || `https://drive.google.com/file/d/${meta.id}/view`;
      this.lastSyncedAt = new Date().toISOString();
      saveCfg({
        fileId: this.fileId,
        webViewLink: this.webViewLink,
        lastSyncedAt: this.lastSyncedAt,
      });
      return meta;
    }

    async downloadXlsx(fileName, folderName) {
      const token = await this.requestToken({ interactive: false });
      const folderId = await this.ensureFolder(folderName);
      const existing = await this.findWorkbookFile(fileName, folderId);
      if (!existing?.id) {
        throw new Error(`No file named "${ensureXlsxExt(fileName)}" found in Google Drive yet.`);
      }
      const res = await fetch(
        `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(existing.id)}?alt=media`,
        { headers: { Authorization: `Bearer ${token}` } }
      );
      if (!res.ok) {
        throw new Error(`Failed to download Drive file (${res.status}).`);
      }
      return res.arrayBuffer();
    }
  }

  function ensureXlsxExt(name) {
    const clean = (name || "Daily_Expenses.xlsx").trim();
    return clean.toLowerCase().endsWith(".xlsx") ? clean : `${clean}.xlsx`;
  }

  window.DriveSync = DriveSync;
})();
