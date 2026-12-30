# frozen_string_literal: true

require "rails_helper"

RSpec.describe SyncLog, type: :model do
  describe "validations" do
    it "accepts all valid directions and statuses without a drive_session" do
      %w[push pull import export backup].each do |dir|
        %w[success failed conflict].each do |st|
          log = described_class.new(direction: dir, status: st, summary: "#{dir} #{st}")
          expect(log).to be_valid
        end
      end
    end

    it "rejects invalid direction or status" do
      log = described_class.new(direction: "invalid", status: "unknown")
      expect(log).not_to be_valid
      expect(log.errors[:direction]).to be_present
      expect(log.errors[:status]).to be_present
    end
  end

  describe ".recent" do
    it "returns at most 20 logs ordered newest first" do
      25.times do |i|
        described_class.create!(direction: "backup", status: "success", summary: "log #{i}", created_at: i.minutes.ago)
      end

      recent = described_class.recent
      expect(recent.size).to eq(20)
      expect(recent.first.summary).to eq("log 0")
      expect(recent.last.summary).to eq("log 19")
    end
  end
end
