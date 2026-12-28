/**
 * Google Drive v3 OAuth 2.0 helper for syncing Daily_Expenses.xlsx.
 * Uses Google Identity Services (GIS) with the minimal `drive.file` scope.
 * Short-lived (~1 hr) access tokens are cached locally so reloads/mobile app switches stay connected.
 */
(function () {
  const SCOPE = "https://www.googleapis.com/auth/drive.file";
  const XLSX_MIME = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
  const FOLDER_MIME = "application/vnd.google-apps.folder";
  const STORAGE_KEY = "spendvibe_drive_cfg_v1";
  const TOKEN_KEY = "spendvibe_drive_tok_v1";

  function escapeQuery(val) {
    return String(val).replace(/\\/g, "\\\\").replace(/'/g, "\\'");
  }

  function extractDriveFileId(input) {
    const raw = String(input || "").trim();
    if (!raw) return "";
    // Match /file/d/<id>, /spreadsheets/d/<id>, /d/<id>
    const dMatch = raw.match(/\/d\/([a-zA-Z0-9_-]{15,})/);
    if (dMatch) return dMatch[1];
    // Match ?id=<id> or &id=<id>
    const idMatch = raw.match(/[?&]id=([a-zA-Z0-9_-]{15,})/);
    if (idMatch) return idMatch[1];
    // Bare Google Drive file ID
    if (/^[a-zA-Z0-9_-]{15,}$/.test(raw)) return raw;
    return "";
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

  function loadToken() {
    try {
      const raw = localStorage.getItem(TOKEN_KEY);
      if (!raw) return { accessToken: "", tokenExpiry: 0 };
      const parsed = JSON.parse(raw);
      if (parsed?.accessToken && Date.now() < Number(parsed.tokenExpiry || 0) - 30_000) {
        return { accessToken: parsed.accessToken, tokenExpiry: Number(parsed.tokenExpiry) };
      }
      localStorage.removeItem(TOKEN_KEY);
    } catch {
      // ignore
    }
    return { accessToken: "", tokenExpiry: 0 };
  }

  function saveToken(accessToken, tokenExpiry) {
    try {
      if (accessToken && tokenExpiry) {
        localStorage.setItem(TOKEN_KEY, JSON.stringify({ accessToken, tokenExpiry }));
      } else {
        localStorage.removeItem(TOKEN_KEY);
      }
    } catch {
      // ignore
    }
  }

  class DriveSync {
    constructor() {
      const cfg = loadCfg();
      const tok = loadToken();
      this.clientId = cfg.clientId || "";
      this.fileId = cfg.fileId || "";
      this.folderId = cfg.folderId || "";
      this.webViewLink = cfg.webViewLink || "";
      this.lastSyncedAt = cfg.lastSyncedAt || "";
      this.accountEmail = cfg.accountEmail || "";
      this.hasGrantedOnce = Boolean(cfg.hasGrantedOnce || cfg.fileId);
      this.accessToken = tok.accessToken;
      this.tokenExpiry = tok.tokenExpiry;
      this.tokenClient = null;
    }

    isConfigured() {
      return Boolean(this.clientId && this.clientId.trim().endsWith(".googleusercontent.com"));
    }

    isConnected() {
      const valid = Boolean(this.accessToken && Date.now() < this.tokenExpiry - 30_000);
      if (!valid && this.accessToken) {
        this.clearToken();
      }
      return valid;
    }

    clearToken() {
      this.accessToken = "";
      this.tokenExpiry = 0;
      saveToken("", 0);
    }

    setClientId(clientId) {
      this.clientId = (clientId || "").trim();
      saveCfg({ clientId: this.clientId });
      this.tokenClient = null;
    }

    setLinkedFile(urlOrId) {
      const id = extractDriveFileId(urlOrId);
      const raw = String(urlOrId || "").trim();
      if (raw && !id) {
        throw new Error("Could not find a valid Google Drive file ID in that link.");
      }
      this.fileId = id;
      this.webViewLink = id ? `https://drive.google.com/file/d/${id}/view` : "";
      saveCfg({ fileId: this.fileId, webViewLink: this.webViewLink });
      return { fileId: this.fileId, webViewLink: this.webViewLink };
    }

    getShareableLink() {
      if (this.webViewLink) return this.webViewLink;
      if (this.fileId) return `https://drive.google.com/file/d/${this.fileId}/view`;
      return "";
    }

    disconnect() {
      if (this.accessToken && window.google?.accounts?.oauth2?.revoke) {
        try {
          window.google.accounts.oauth2.revoke(this.accessToken);
        } catch {
          // ignore revoke error
        }
      }
      this.clearToken();
      this.fileId = "";
      this.folderId = "";
      this.webViewLink = "";
      this.accountEmail = "";
      this.lastSyncedAt = "";
      this.hasGrantedOnce = false;
      saveCfg({
        fileId: "",
        folderId: "",
        webViewLink: "",
        accountEmail: "",
        lastSyncedAt: "",
        hasGrantedOnce: false,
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
        const opts = {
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
            this.hasGrantedOnce = true;
            saveToken(this.accessToken, this.tokenExpiry);
            saveCfg({ hasGrantedOnce: true });
            this.fetchAccountInfo().catch(() => {});
            resolve(this.accessToken);
          },
          error_callback: (err) => {
            reject(new Error(err?.message || "Google sign-in popup was closed or blocked."));
          },
        };
        if (this.accountEmail) opts.hint = this.accountEmail;
        const client = window.google.accounts.oauth2.initTokenClient(opts);
        this.tokenClient = client;
        // Skip forced consent on repeat reconnects so Google grants seamlessly in 1 tap.
        client.requestAccessToken({ prompt: "" });
      });
    }

    async fetchJson(url, options = {}) {
      const token = await this.requestToken({ interactive: false }).catch(() => {
        const err = new Error("Google Drive session expired. Tap Reconnect to continue syncing.");
        err.code = "TOKEN_EXPIRED";
        throw err;
      });
      const res = await fetch(url, {
        ...options,
        headers: {
          Authorization: `Bearer ${token}`,
          ...(options.headers || {}),
        },
      });
      if (res.status === 401) {
        this.clearToken();
        const err = new Error("Google Drive session expired. Tap Reconnect to continue syncing.");
        err.code = "TOKEN_EXPIRED";
        throw err;
      }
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

    async findWorkbookFile(fileName, folderId, { strictId = false } = {}) {
      const cleanName = ensureXlsxExt(fileName);
      if (this.fileId) {
        try {
          const meta = await this.fetchJson(
            `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(this.fileId)}?fields=id,name,mimeType,webViewLink,trashed`
          );
          if (meta?.id && !meta.trashed) {
            if (meta.mimeType === "application/vnd.google-apps.spreadsheet") {
              const err = new Error("That link is a Google Sheet, not an .xlsx file. Paste the .xlsx file link copied from SpendVibe.");
              err.code = "WRONG_FILE_TYPE";
              throw err;
            }
            this.webViewLink = meta.webViewLink || `https://drive.google.com/file/d/${meta.id}/view`;
            saveCfg({ webViewLink: this.webViewLink });
            return meta;
          }
        } catch (err) {
          if (err?.code === "TOKEN_EXPIRED" || err?.code === "WRONG_FILE_TYPE") throw err;
          if (strictId) {
            const accessErr = new Error(
              "Cannot access that Drive file ID. Make sure you pasted the .xlsx link created by SpendVibe (or clear the link to create a new file)."
            );
            accessErr.code = "FILE_ACCESS_DENIED";
            throw accessErr;
          }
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
        this.webViewLink = file.webViewLink || `https://drive.google.com/file/d/${file.id}/view`;
        saveCfg({ fileId: this.fileId, webViewLink: this.webViewLink });
        return file;
      }
      return null;
    }

    async uploadXlsx(blob, fileName, folderName) {
      const cleanName = ensureXlsxExt(fileName);
      const token = await this.requestToken({ interactive: false });
      const hadPinnedId = Boolean(this.fileId);
      const folderId = hadPinnedId ? "" : await this.ensureFolder(folderName);
      const existing = await this.findWorkbookFile(cleanName, folderId, { strictId: hadPinnedId });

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
        if (res.status === 401) {
          this.clearToken();
          const err = new Error("Google Drive session expired. Tap Reconnect to continue syncing.");
          err.code = "TOKEN_EXPIRED";
          throw err;
        }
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
      if (res.status === 401) {
        this.clearToken();
        const err = new Error("Google Drive session expired. Tap Reconnect to continue syncing.");
        err.code = "TOKEN_EXPIRED";
        throw err;
      }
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
      const hadPinnedId = Boolean(this.fileId);
      const folderId = hadPinnedId ? "" : await this.ensureFolder(folderName);
      const existing = await this.findWorkbookFile(fileName, folderId, { strictId: hadPinnedId });
      if (!existing?.id) {
        const err = new Error(`No file named "${ensureXlsxExt(fileName)}" found in Google Drive yet.`);
        err.code = "FILE_NOT_FOUND";
        throw err;
      }
      const res = await fetch(
        `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(existing.id)}?alt=media`,
        { headers: { Authorization: `Bearer ${token}` } }
      );
      if (res.status === 401) {
        this.clearToken();
        const err = new Error("Google Drive session expired. Tap Reconnect to continue syncing.");
        err.code = "TOKEN_EXPIRED";
        throw err;
      }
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
  window.extractDriveFileId = extractDriveFileId;
})();
