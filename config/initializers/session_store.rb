# frozen_string_literal: true

# HttpOnly session cookie storing ONLY a random session key UUID & OAuth CSRF state.
# ZERO financial data is ever stored in cookies or browser storage.
Rails.application.config.session_store :cookie_store,
  key: "_spendvibe_session",
  httponly: true,
  same_site: :lax,
  secure: Rails.env.production?,
  expire_after: 90.days
