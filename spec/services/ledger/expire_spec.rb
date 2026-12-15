require "rails_helper"

RSpec.describe "Expire-first in Redeem and Reverse" do
  include ActiveSupport::Testing::TimeHelpers

  let(:account) { create(:account) }

  def earn(amount, key:, expires_at:)
    Ledger::Earn.call(account_id: account.id, amount: amount, idempotency_key: key, expires_at: expires_at).entry
  end

  def redeem(amount, key)
    Ledger::Redeem.call(account_id: account.id, amount: amount, idempotency_key: key)
  end

  it "does not let expired points be redeemed, and rolls the expiry back on rejection" do
    short = earn(100, key: "a", expires_at: 1.day.from_now)
    earn(50, key: "b", expires_at: 1.year.from_now)

    travel_to(2.days.from_now) do
      expect { redeem(120, "r1") }.to raise_error(Ledger::InsufficientBalance)
      expect(LedgerEntry.where(entry_type: "expire")).to be_empty

      expect(redeem(50, "r2").created).to be true
      expire = LedgerEntry.find_by!(entry_type: "expire")
      expect(expire).to have_attributes(amount: -100, idempotency_key: "expire:batch:#{short.batch.id}")
      expect(account.reload.balance).to eq 0
    end
  end

  it "expires a due batch before reversing, so the reversible amount is 0" do
    earned = earn(100, key: "a", expires_at: 1.day.from_now)
    redeem(30, "r1")

    travel_to(2.days.from_now) do
      expect {
        Ledger::Reverse.call(entry_id: earned.id, amount: 10, idempotency_key: "v1")
      }.to raise_error(Ledger::ExceedsReversible)
    end
  end

  it "rolls back the expire entry when a reverse is rejected after expiry" do
    earned = earn(100, key: "a", expires_at: 1.day.from_now)

    travel_to(2.days.from_now) do
      expect {
        Ledger::Reverse.call(entry_id: earned.id, amount: 10, idempotency_key: "v1")
      }.to raise_error(Ledger::ExceedsReversible)

      expect(LedgerEntry.where(entry_type: "expire")).to be_empty
      expect(earned.batch.reload.remaining).to eq 100
      expect(account.reload.balance).to eq 100
    end
  end
end
