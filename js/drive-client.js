/**
 * Pure in-memory Google Drive v3 OAuth 2.0 client.
 *
 * SECURITY & PRIVACY GUARANTEE:
 * - ZERO financial data (transactions, balances, categories) is ever stored in cookies or browser storage.
 * - ZERO cookies are used.
 * - Non-sensitive connection pointers (Client ID, File ID, folder/file name) are saved in localStorage
 *   so you never need to expose them in a public repo or retype them after opening a new tab.
 * - The short-lived (~1 hr) OAuth access token is kept ONLY in sessionStorage:
 *   it survives page refreshes in the same tab (auto-pulling your .xlsx without reconnecting)
 *   and is automatically wiped when you close the tab.
 */
(function (global) {
  "use strict";

  const C = global.SpendVibeConstants;
  const XLSX_MIME = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
  const GSHEET_MIME = "application/vnd.google-apps.spreadsheet";
  const FOLDER_MIME = "application/vnd.google-apps.folder";
  const SCOPE_FILE = "https://www.googleapis.com/auth/drive.file";
  const SCOPE_FULL = "https://www.googleapis.com/auth/drive";

  const CONN_STORAGE_KEY = "spendvibe_conn_v1";
  const TOKEN_SESSION_KEY = "spendvibe_tok_v1";

  function safeReadJson(storage, key) {
    try {
      const raw = storage?.getItem(key);
      return raw ? JSON.parse(raw) : null;
    } catch {
      return null;
    }
  }

  function safeWriteJson(storage, key, val) {
    try {
      if (val == null) storage?.removeItem(key);
      else storage?.setItem(key, JSON.stringify(val));
    } catch {
      // ignore storage quota/privacy restrictions
    }
  }

  function escapeQuery(val) {
    return String(val).replace(/\\/g, "\\\\").replace(/'/g, "\\'");
  }

  class DriveClient {
    constructor() {
      const cfg = global.SPENDVIBE_CONFIG || {};
      const saved = safeReadJson(global.localStorage, CONN_STORAGE_KEY) || {};
      const tok = safeReadJson(global.sessionStorage, TOKEN_SESSION_KEY) || {};

      // Non-sensitive connection pointers (saved locally, never financial data)
      this.clientId = String(saved.clientId || cfg.GOOGLE_CLIENT_ID || "").trim();
      this.fileId = C.extractDriveFileId(saved.fileId || cfg.DRIVE_FILE_ID || "");
      this.folderName = String(saved.folderName || cfg.DRIVE_FOLDER_NAME || "SpendVibe").trim();
      this.fileName = String(saved.fileName || cfg.DRIVE_FILE_NAME || "SpendVibe.xlsx").trim();
      this.useFullScope = typeof saved.useFullScope === "boolean"
        ? saved.useFullScope
        : Boolean(cfg.USE_FULL_DRIVE_SCOPE);

      // Pure in-memory session state
      this.folderId = "";
      this.actualFileName = this.fileName;
      this.mimeType = XLSX_MIME;
      this.webViewLink = this.fileId ? `https://drive.google.com/file/d/${this.fileId}/view` : "";
      this.modifiedTime = "";
      this.md5Checksum = "";
      this.accountEmail = "";
      this.lastSyncedAt = "";
      this.isReadOnlySheet = false;

      // Tab-scoped sessionStorage token (survives F5 refresh, cleared on tab close)
      const tokenValid = Boolean(tok.accessToken && Date.now() < Number(tok.tokenExpiry || 0) - 30_000);
      this.accessToken = tokenValid ? tok.accessToken : "";
      this.tokenExpiry = tokenValid ? Number(tok.tokenExpiry) : 0;
      this.tokenScope = tokenValid ? String(tok.tokenScope || "") : "";
      if (!tokenValid && tok.accessToken) {
        safeWriteJson(global.sessionStorage, TOKEN_SESSION_KEY, null);
      }

      this.tokenClient = null;
      this.tokenClientKey = "";
    }

    persistConnectionConfig() {
      safeWriteJson(global.localStorage, CONN_STORAGE_KEY, {
        clientId: this.clientId,
        fileId: this.fileId,
        folderName: this.folderName,
        fileName: this.fileName,
        useFullScope: this.useFullScope,
      });
    }

    persistToken() {
      if (this.accessToken && this.tokenExpiry) {
        safeWriteJson(global.sessionStorage, TOKEN_SESSION_KEY, {
          accessToken: this.accessToken,
          tokenExpiry: this.tokenExpiry,
          tokenScope: this.tokenScope,
        });
      } else {
        safeWriteJson(global.sessionStorage, TOKEN_SESSION_KEY, null);
      }
    }

    hasSavedConnection() {
      return Boolean(this.clientId && this.clientId.endsWith(".googleusercontent.com"));
    }

    getDesiredScope() {
      return this.useFullScope ? SCOPE_FULL : SCOPE_FILE;
    }

    isConfigured() {
      return Boolean(this.clientId && this.clientId.endsWith(".googleusercontent.com"));
    }

    hasValidToken() {
      if (!this.accessToken) return false;
      if (Date.now() >= this.tokenExpiry - 30_000) {
        this.accessToken = "";
        this.tokenExpiry = 0;
        this.tokenScope = "";
        this.persistToken();
        return false;
      }
      return true;
    }

    setConfig({ clientId, fileInput, fileName, folderName, useFullScope }) {
      if (typeof clientId === "string") {
        this.clientId = clientId.trim();
      }
      if (typeof fileInput === "string") {
        const raw = fileInput.trim();
        if (!raw) {
          this.fileId = "";
          this.webViewLink = "";
        } else {
          const parsed = C.extractDriveFileId(raw);
          if (!parsed) {
            throw new Error("Could not extract a valid Google Drive file ID from that link.");
          }
          this.fileId = parsed;
          this.webViewLink = `https://drive.google.com/file/d/${parsed}/view`;
        }
      }
      if (typeof fileName === "string" && fileName.trim()) {
        this.fileName = fileName.trim().endsWith(".xlsx") ? fileName.trim() : `${fileName.trim()}.xlsx`;
      }
      if (typeof folderName === "string" && folderName.trim()) {
        this.folderName = folderName.trim();
      }
      if (typeof useFullScope === "boolean") {
        this.useFullScope = useFullScope;
      }
      this.persistConnectionConfig();
    }

    resetSession({ clearConfig = false } = {}) {
      if (this.accessToken && global.google?.accounts?.oauth2?.revoke) {
        try {
          global.google.accounts.oauth2.revoke(this.accessToken, () => {});
        } catch {
          // ignore revoke errors
        }
      }
      this.accessToken = "";
      this.tokenExpiry = 0;
      this.tokenScope = "";
      this.persistToken();
      this.accountEmail = "";
      this.modifiedTime = "";
      this.md5Checksum = "";
      this.lastSyncedAt = "";
      this.isReadOnlySheet = false;
      this.folderId = "";
      if (clearConfig) {
        this.clientId = "";
        this.fileId = "";
        this.webViewLink = "";
        this.actualFileName = this.fileName;
        safeWriteJson(global.localStorage, CONN_STORAGE_KEY, null);
      }
    }

    ensureGisLoaded() {
      if (!global.google?.accounts?.oauth2?.initTokenClient) {
        throw new Error(
          "Google Identity Services failed to load. Check your internet connection or disable strict script blockers for accounts.google.com."
        );
      }
    }

    async requestToken({ prompt = "consent" } = {}) {
      if (!this.isConfigured()) {
        throw new Error("Enter a valid Google OAuth Web Client ID ending in .googleusercontent.com.");
      }
      this.ensureGisLoaded();

      const scope = this.getDesiredScope();
      const key = `${this.clientId}|${scope}`;

      return new Promise((resolve, reject) => {
        const callback = (resp) => {
          if (resp.error) {
            const msg =
              resp.error === "popup_closed_by_user"
                ? "Google sign-in popup was closed."
                : resp.error_description || resp.error;
            reject(new Error(msg));
            return;
          }
          this.accessToken = resp.access_token;
          const expiresIn = Number(resp.expires_in || 3500);
          this.tokenExpiry = Date.now() + expiresIn * 1000;
          this.tokenScope = scope;
          this.persistToken();
          resolve(this.accessToken);
        };

        if (!this.tokenClient || this.tokenClientKey !== key) {
          this.tokenClient = global.google.accounts.oauth2.initTokenClient({
            client_id: this.clientId,
            scope,
            callback,
            error_callback: (err) => {
              reject(new Error(err?.message || "Google sign-in failed or popup was blocked."));
            },
          });
          this.tokenClientKey = key;
        } else {
          this.tokenClient.callback = callback;
        }

        this.tokenClient.requestAccessToken({ prompt });
      });
    }

    async fetchJSON(url, options = {}) {
      if (!this.hasValidToken()) {
        const err = new Error("Your Google session expired. Tap Reconnect to continue syncing.");
        err.code = "AUTH_EXPIRED";
        throw err;
      }
      const headers = {
        Authorization: `Bearer ${this.accessToken}`,
        ...(options.headers || {}),
      };
      const res = await fetch(url, { ...options, headers });
      if (res.status === 401) {
        this.accessToken = "";
        this.tokenExpiry = 0;
        this.tokenScope = "";
        this.persistToken();
        const err = new Error("Google authorization expired. Tap Reconnect to sign in again.");
        err.code = "AUTH_EXPIRED";
        throw err;
      }
      if (!res.ok) {
        let detail = "";
        try {
          const data = await res.json();
          detail = data?.error?.message || "";
        } catch {
          detail = await res.text().catch(() => "");
        }
        const err = new Error(detail || `Google Drive request failed (${res.status}).`);
        err.status = res.status;
        throw err;
      }
      return res.json();
    }

    async fetchAccountEmail() {
      try {
        const data = await this.fetchJSON("https://www.googleapis.com/drive/v3/about?fields=user(emailAddress,displayName)");
        this.accountEmail = data?.user?.emailAddress || data?.user?.displayName || "";
      } catch {
        // non-fatal
      }
      return this.accountEmail;
    }

    async findFolderByName(name) {
      const q = `name = '${escapeQuery(name)}' and mimeType = '${FOLDER_MIME}' and trashed = false`;
      const data = await this.fetchJSON(
        `https://www.googleapis.com/drive/v3/files?q=${encodeURIComponent(q)}&fields=files(id,name)&pageSize=5`
      );
      return data.files && data.files.length > 0 ? data.files[0].id : "";
    }

    async createFolder(name) {
      const data = await this.fetchJSON("https://www.googleapis.com/drive/v3/files?fields=id,name", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          name,
          mimeType: FOLDER_MIME,
        }),
      });
      return data.id;
    }

    async findWorkbookInDrive() {
      const q = `name = '${escapeQuery(this.fileName)}' and mimeType = '${XLSX_MIME}' and trashed = false`;
      const data = await this.fetchJSON(
        `https://www.googleapis.com/drive/v3/files?q=${encodeURIComponent(q)}&orderBy=modifiedTime desc&fields=files(id,name,mimeType,modifiedTime,md5Checksum,webViewLink,parents)&pageSize=5`
      );
      return data.files && data.files.length > 0 ? data.files[0] : null;
    }

    async getFileMetadata(fileId) {
      return await this.fetchJSON(
        `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(fileId)}?fields=id,name,mimeType,modifiedTime,md5Checksum,webViewLink,trashed`
      );
    }

    async createWorkbookFile(initialBuffer) {
      if (!this.folderId) {
        this.folderId = await this.findFolderByName(this.folderName);
        if (!this.folderId) {
          this.folderId = await this.createFolder(this.folderName);
        }
      }

      const metadata = {
        name: this.fileName,
        mimeType: XLSX_MIME,
        parents: [this.folderId],
      };

      const boundary = `spendvibe_${Date.now().toString(36)}`;
      const encoder = new TextEncoder();
      const head = encoder.encode(
        `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${JSON.stringify(metadata)}\r\n--${boundary}\r\nContent-Type: ${XLSX_MIME}\r\n\r\n`
      );
      const tail = encoder.encode(`\r\n--${boundary}--`);
      const bodyBytes = new Uint8Array(initialBuffer);
      const combined = new Uint8Array(head.length + bodyBytes.length + tail.length);
      combined.set(head, 0);
      combined.set(bodyBytes, head.length);
      combined.set(tail, head.length + bodyBytes.length);

      const res = await fetch(
        "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name,mimeType,modifiedTime,md5Checksum,webViewLink",
        {
          method: "POST",
          headers: {
            Authorization: `Bearer ${this.accessToken}`,
            "Content-Type": `multipart/related; boundary=${boundary}`,
          },
          body: combined,
        }
      );

      if (!res.ok) {
        let msg = "";
        try {
          msg = (await res.json())?.error?.message || "";
        } catch {
          msg = await res.text().catch(() => "");
        }
        throw new Error(msg || `Could not create ${this.fileName} on Google Drive (${res.status}).`);
      }

      const meta = await res.json();
      this.applyMeta(meta);
      this.lastSyncedAt = new Date().toISOString();
      return meta;
    }

    applyMeta(meta) {
      this.fileId = meta.id;
      this.actualFileName = meta.name || this.fileName;
      this.mimeType = meta.mimeType || XLSX_MIME;
      this.modifiedTime = meta.modifiedTime || "";
      this.md5Checksum = meta.md5Checksum || "";
      this.webViewLink = meta.webViewLink || `https://drive.google.com/file/d/${meta.id}/view`;
      this.isReadOnlySheet = this.mimeType === GSHEET_MIME;
      this.persistConnectionConfig();
    }

    /**
     * Resolve workbook file (linked ID -> search by name -> create fresh).
     * Returns { buffer, created, meta }.
     */
    async connectAndPull(createBufferFn) {
      await this.fetchAccountEmail();

      if (this.fileId) {
        try {
          const meta = await this.getFileMetadata(this.fileId);
          if (meta.trashed) {
            throw new Error(`"${meta.name}" is in Google Drive Trash. Restore it or clear the file link.`);
          }
          this.applyMeta(meta);
          const buffer = await this.downloadFileBytes(meta);
          return { buffer, created: false, meta };
        } catch (err) {
          if (err.status === 404 && !this.useFullScope) {
            throw new Error(
              "File not found with minimal `drive.file` access. If this .xlsx was created outside SpendVibe, enable the broader Drive access checkbox and sign in again."
            );
          }
          throw err;
        }
      }

      const existing = await this.findWorkbookInDrive();
      if (existing) {
        this.applyMeta(existing);
        const buffer = await this.downloadFileBytes(existing);
        return { buffer, created: false, meta: existing };
      }

      const initialBuffer = await createBufferFn();
      const meta = await this.createWorkbookFile(initialBuffer);
      return { buffer: initialBuffer, created: true, meta };
    }

    async downloadFileBytes(meta) {
      if (!this.hasValidToken()) {
        const err = new Error("Your Google session expired. Tap Reconnect.");
        err.code = "AUTH_EXPIRED";
        throw err;
      }

      const isGSheet = meta.mimeType === GSHEET_MIME;
      const url = isGSheet
        ? `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(meta.id)}/export?mimeType=${encodeURIComponent(XLSX_MIME)}`
        : `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(meta.id)}?alt=media`;

      const res = await fetch(url, {
        headers: { Authorization: `Bearer ${this.accessToken}` },
        cache: "no-store",
      });
      if (res.status === 401) {
        this.accessToken = "";
        this.tokenExpiry = 0;
        this.tokenScope = "";
        this.persistToken();
        const err = new Error("Google authorization expired. Tap Reconnect.");
        err.code = "AUTH_EXPIRED";
        throw err;
      }
      if (!res.ok) {
        let msg = "";
        try {
          msg = (await res.json())?.error?.message || "";
        } catch {
          msg = await res.text().catch(() => "");
        }
        throw new Error(msg || `Failed to download workbook from Google Drive (${res.status}).`);
      }
      this.lastSyncedAt = new Date().toISOString();
      return await res.arrayBuffer();
    }

    async pullLatest() {
      if (!this.fileId) {
        throw new Error("No Google Drive file is linked yet.");
      }
      const meta = await this.getFileMetadata(this.fileId);
      if (meta.trashed) {
        throw new Error(`"${meta.name}" is in Google Drive Trash.`);
      }
      this.applyMeta(meta);
      const buffer = await this.downloadFileBytes(meta);
      return { buffer, meta };
    }

    async pushWorkbook(buffer, { force = false } = {}) {
      if (!this.fileId) {
        throw new Error("No Google Drive file is linked yet.");
      }
      if (this.isReadOnlySheet) {
        const err = new Error(
          "This file is a native Google Sheet (not .xlsx). To keep .xlsx as the source of truth, download this file as .xlsx or create a fresh SpendVibe.xlsx on Drive."
        );
        err.code = "READ_ONLY_SHEET";
        throw err;
      }

      // Optimistic conflict check before overwriting Drive .xlsx
      if (!force && (this.md5Checksum || this.modifiedTime)) {
        const remote = await this.getFileMetadata(this.fileId);
        const changed =
          (remote.md5Checksum && this.md5Checksum && remote.md5Checksum !== this.md5Checksum) ||
          (remote.modifiedTime && this.modifiedTime && remote.modifiedTime !== this.modifiedTime);
        if (changed) {
          const err = new Error(
            "The .xlsx file on Google Drive was modified elsewhere since your last refresh. Pull latest first so you don't overwrite those edits."
          );
          err.code = "CONFLICT";
          err.remoteMeta = remote;
          throw err;
        }
      }

      const res = await fetch(
        `https://www.googleapis.com/upload/drive/v3/files/${encodeURIComponent(this.fileId)}?uploadType=media&fields=id,name,mimeType,modifiedTime,md5Checksum,webViewLink`,
        {
          method: "PATCH",
          headers: {
            Authorization: `Bearer ${this.accessToken}`,
            "Content-Type": XLSX_MIME,
          },
          body: buffer,
        }
      );

      if (res.status === 401) {
        this.accessToken = "";
        this.tokenExpiry = 0;
        this.tokenScope = "";
        this.persistToken();
        const err = new Error("Google authorization expired. Tap Reconnect to save your change.");
        err.code = "AUTH_EXPIRED";
        throw err;
      }
      if (!res.ok) {
        let msg = "";
        try {
          msg = (await res.json())?.error?.message || "";
        } catch {
          msg = await res.text().catch(() => "");
        }
        throw new Error(msg || `Failed to upload .xlsx to Google Drive (${res.status}).`);
      }

      const meta = await res.json();
      this.applyMeta(meta);
      this.lastSyncedAt = new Date().toISOString();
      return meta;
    }
  }

  global.SpendVibeDrive = new DriveClient();
})(window);
