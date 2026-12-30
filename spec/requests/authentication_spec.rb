# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Authentication guard", type: :request do
  it "redirects unauthenticated requests to Devise sign in page" do
    [ root_path, bank_accounts_path, categories_path, sync_path, drive_settings_path, new_import_path ].each do |path|
      get path
      expect(response).to redirect_to(new_user_session_path)
    end

    get new_user_session_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Sign in to SpendVibe")
    expect(response.body).not_to include("Connect Drive")
  end

  it "allows access after signing in via Devise" do
    user = User.create!(email: "user@spendvibe.local", password: "password123", password_confirmation: "password123")
    post user_session_path, params: { user: { email: user.email, password: "password123" } }
    expect(response).to redirect_to(root_path)

    follow_redirect!
    expect(response).to have_http_status(:ok)
  end
end
