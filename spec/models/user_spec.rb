# frozen_string_literal: true

require "rails_helper"

RSpec.describe User, type: :model do
  describe "Devise authentication and validations" do
    it "is valid with a unique email and valid password" do
      user = described_class.new(email: "owner@spendvibe.local", password: "password123", password_confirmation: "password123")
      expect(user).to be_valid
    end

    it "rejects missing email, invalid email format, short password, and duplicate email" do
      described_class.create!(email: "owner@spendvibe.local", password: "password123", password_confirmation: "password123")

      bad = described_class.new(email: "not-an-email", password: "123", password_confirmation: "456")
      expect(bad).not_to be_valid
      expect(bad.errors[:email]).to be_present
      expect(bad.errors[:password]).to be_present
      expect(bad.errors[:password_confirmation]).to be_present

      dup = described_class.new(email: "OWNER@spendvibe.local", password: "password123", password_confirmation: "password123")
      expect(dup).not_to be_valid
      expect(dup.errors[:email]).to be_present
    end

    it "authenticates with valid_password? and supports password reset tokens" do
      original_method = ActionMailer::Base.delivery_method
      ActionMailer::Base.delivery_method = :test
      user = described_class.create!(email: "auth@spendvibe.local", password: "password123", password_confirmation: "password123")
      expect(user.valid_password?("password123")).to be true
      expect(user.valid_password?("wrongpassword")).to be false

      raw_token = user.send_reset_password_instructions
      expect(raw_token).to be_present
      expect(user.reload.reset_password_token).to be_present
      expect(user.reset_password_sent_at).to be_present
    ensure
      ActionMailer::Base.delivery_method = original_method
    end
  end
end
