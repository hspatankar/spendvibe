/**
 * Optional static defaults for SpendVibe.
 *
 * SpendVibe stores ZERO data in cookies, localStorage, sessionStorage, or IndexedDB.
 * You can leave these blank and enter them in the Connect panel each session,
 * or set your public Google OAuth Web Client ID & Drive file link here so you
 * only need one tap ("Sign in with Google") when opening the app on phone/desktop.
 *
 * NOTE: OAuth 2.0 Web Client IDs are public identifiers (never put a Client Secret here).
 */
window.SPENDVIBE_CONFIG = {
  // Example: "1234567890-abcdef.apps.googleusercontent.com"
  GOOGLE_CLIENT_ID: "",

  // Optional: Paste an existing Google Drive .xlsx file ID or URL to open it directly.
  // Leave blank to auto-find/create SpendVibe/SpendVibe.xlsx on your Drive.
  DRIVE_FILE_ID: "",

  // Folder & filename used when creating a fresh .xlsx workbook in Google Drive.
  DRIVE_FOLDER_NAME: "SpendVibe",
  DRIVE_FILE_NAME: "SpendVibe.xlsx",

  // Default false uses minimal `drive.file` scope (recommended).
  // Set true only if you want to open an existing .xlsx created outside SpendVibe.
  USE_FULL_DRIVE_SCOPE: false,
};
