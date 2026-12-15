require "rails_helper"

RSpec.describe Ledger::Earn do
  let(:account) { create(:account) }

  def earn(amount: 100, key: "k1", account_id: account.id, **extra)
    described_class.call(account_id: account_id, amount: amount, idempotency_key: key, **extra)
  end

  it "posts an earn entry, a batch, and credits the balance" do
    result = earn

    expect(result.created).to be true
    expect(result.entry).to have_attributes(entry_type: "earn", amount: 100)
    expect(account.reload.balance).to eq 100
    batch = Batch.sole
    expect(batch).to have_attributes(original: 100, remaining: 100, earn_entry_id: result.entry.id)
    expect(batch.expires_at).to be_within(1.minute).of(12.months.from_now)
  end

  it "stores an explicit expires_at" do
    at = 3.days.from_now.change(usec: 0)
    earn(expires_at: at)
    expect(Batch.sole.expires_at).to eq at
  end

  it "replays the same key and body without posting twice" do
    first = earn
    second = earn

    expect(second.created).to be false
    expect(second.entry.id).to eq first.entry.id
    expect(account.reload.balance).to eq 100
    expect(LedgerEntry.count).to eq 1
  end

  it "raises IdempotencyConflict for the same key with a different amount" do
    earn
    expect { earn(amount: 50) }.to raise_error(Ledger::IdempotencyConflict)
  end

  it "raises IdempotencyConflict for the same key on a different account" do
    earn
    expect { earn(account_id: create(:account).id) }.to raise_error(Ledger::IdempotencyConflict)
  end
end
