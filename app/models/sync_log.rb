# frozen_string_literal: true

class SyncLog < ApplicationRecord
  belongs_to :drive_session, optional: true

  scope :recent, -> { order(created_at: :desc).limit(20) }

  validates :direction, inclusion: { in: %w[push pull import export backup] }
  validates :status, inclusion: { in: %w[success failed conflict] }
end
