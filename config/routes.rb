Rails.application.routes.draw do
  devise_for :users
  get "up" => "rails/health#show", as: :rails_health_check
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest

  root "dashboard#index"
  get "dashboard", to: "dashboard#index"

  # Transactions (PostgreSQL)
  resources :transactions, only: %i[create update destroy]

  # Banks & Bank Accounts (each active account gets its own .xlsx sheet tab)
  resources :banks, only: %i[create update destroy]
  resources :bank_accounts, only: %i[index create update destroy] do
    resources :yearly_opening_balances, only: %i[create destroy] do
      collection do
        post :carry_forward
      end
    end
  end

  # Categories: Income Types, Expense Types (with budgets), Payment Modes
  get "categories", to: "categories#index", as: :categories
  resources :income_types, only: %i[create update destroy]
  resources :expense_types, only: %i[create update destroy]
  resources :payment_modes, only: %i[create update destroy]

  # Bank statement / .xlsx upload (imports into PostgreSQL with duplicate check)
  get "imports/new", to: "imports#new", as: :new_import
  post "imports/preview", to: "imports#preview", as: :preview_import
  post "imports/confirm", to: "imports#confirm", as: :confirm_import
  delete "imports/cancel", to: "imports#cancel", as: :cancel_import

  # Explicit Sync with Google Drive .xlsx + Download + Synchronous DB Backup
  get "sync", to: "sync#index", as: :sync
  post "sync/push", to: "sync#push", as: :sync_push
  post "sync/pull", to: "sync#pull", as: :sync_pull
  post "sync/backup", to: "sync#backup", as: :sync_backup
  get "sync/backup/download", to: "sync#download_backup", as: :download_db_backup
  get "sync/download", to: "sync#download", as: :download_workbook

  # Server-side Google OAuth 2.0 (persistent encrypted refresh token)
  get "drive/settings", to: "drive#settings", as: :drive_settings
  post "drive/connect", to: "drive#connect", as: :connect_drive
  get "auth/google/callback", to: "drive#callback", as: :google_oauth_callback
  post "drive/disconnect", to: "drive#disconnect", as: :disconnect_drive
  post "drive/forget", to: "drive#forget", as: :forget_drive
end
