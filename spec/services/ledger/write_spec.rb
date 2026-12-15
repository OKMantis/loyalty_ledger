require "rails_helper"

RSpec.describe Ledger::Write do
  it "raises IdempotencyConflict when the key races in from another account" do
    mine = create(:account)
    other = create(:account)
    Ledger::Earn.call(account_id: other.id, amount: 10, idempotency_key: "shared")

    # Simulate losing the race: the pre-lock lookup misses, the unique index then fires.
    calls = 0
    allow(LedgerEntry).to receive(:find_by).and_wrap_original do |original, *args, **kw|
      calls += 1
      calls == 1 ? nil : original.call(*args, **kw)
    end

    expect {
      Ledger::Earn.call(account_id: mine.id, amount: 10, idempotency_key: "shared")
    }.to raise_error(Ledger::IdempotencyConflict)
    expect(mine.reload.balance).to eq 0
  end
end
