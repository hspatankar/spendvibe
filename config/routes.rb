Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest

  root "dashboard#index"
  get "dashboard", to: "dashboard#index"
  post "dashboard/refresh", to: "dashboard#refresh", as: :refresh_drive
  get "dashboard/download", to: "dashboard#download", as: :download_workbook

  # Local .xlsx mode (no Google OAuth required)
  post "workbook/blank", to: "workbooks#create_blank", as: :blank_workbook
  post "workbook/open", to: "workbooks#open_local", as: :open_local_workbook

  # Transactions (written straight to .xlsx)
  resources :transactions, only: %i[create update destroy]

  # Opening balances per bank sheet (stored in cell A4 of each sheet)
  patch "opening_balances", to: "opening_balances#update", as: :opening_balances

  # Bank statement / .xlsx upload (merges missing entries with duplicate detection)
  get "imports/new", to: "imports#new", as: :new_import
  post "imports/preview", to: "imports#preview", as: :preview_import
  post "imports/confirm", to: "imports#confirm", as: :confirm_import
  delete "imports/cancel", to: "imports#cancel", as: :cancel_import

  # Server-side Google OAuth 2.0 + Drive connection (with refresh token!)
  get "drive/settings", to: "drive#settings", as: :drive_settings
  post "drive/connect", to: "drive#connect", as: :connect_drive
  get "auth/google/callback", to: "drive#callback", as: :google_oauth_callback
  post "drive/disconnect", to: "drive#disconnect", as: :disconnect_drive
  post "drive/forget", to: "drive#forget", as: :forget_drive
end
