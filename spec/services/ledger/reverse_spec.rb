require "rails_helper"

RSpec.describe Ledger::Reverse do
  let(:account) { create(:account) }
  let!(:earn) { Ledger::Earn.call(account_id: account.id, amount: 100, idempotency_key: "e1").entry }

  def reverse(amount = nil, key: "k1", entry: earn)
    described_class.call(entry_id: entry.id, amount: amount, idempotency_key: key)
  end

  it "reverses the full amount by default from the earn's own batch" do
    result = reverse

    expect(result.created).to be true
    expect(result.entry).to have_attributes(entry_type: "reverse", amount: -100, reversed_entry_id: earn.id)
    expect(earn.batch.reload.remaining).to eq 0
    expect(account.reload.balance).to eq 0
    expect(result.entry.batch_allocations.pluck(:batch_id, :amount)).to eq [ [ earn.batch.id, 100 ] ]
  end

  it "allows partial reversals up to the original and no further" do
    reverse(30, key: "k1")
    reverse(70, key: "k2")

    expect(account.reload.balance).to eq 0
    expect { reverse(1, key: "k3") }.to raise_error(Ledger::ExceedsReversible)
    expect(LedgerEntry.where(entry_type: "reverse").count).to eq 2
  end

  it "replays the same key without reversing twice and conflicts on a different amount" do
    reverse(30)
    replay = reverse(30)

    expect(replay.created).to be false
    expect(account.reload.balance).to eq 70
    expect { reverse(31) }.to raise_error(Ledger::IdempotencyConflict)
  end

  it "refuses to reverse points that were already spent (option A) but allows the unspent part" do
    Ledger::Redeem.call(account_id: account.id, amount: 80, idempotency_key: "r1")

    expect { reverse(100) }.to raise_error(Ledger::ExceedsReversible)
    expect(reverse(20, key: "k2").created).to be true
    expect(account.reload.balance).to eq 0
  end

  it "only touches the reversed earn's batch" do
    other = Ledger::Earn.call(account_id: account.id, amount: 100, idempotency_key: "e2").entry
    Ledger::Redeem.call(account_id: account.id, amount: 100, idempotency_key: "r1") # drains the first earn

    reverse(50, key: "k2", entry: other)

    expect(earn.batch.reload.remaining).to eq 0
    expect(other.batch.reload.remaining).to eq 50
    expect(account.reload.balance).to eq 50
  end

  it "rejects reversing a redeem or a reverse entry" do
    redeem = Ledger::Redeem.call(account_id: account.id, amount: 10, idempotency_key: "r1").entry
    reversal = reverse(10).entry

    expect { reverse(5, key: "k2", entry: redeem) }.to raise_error(Ledger::NotReversible)
    expect { reverse(5, key: "k3", entry: reversal) }.to raise_error(Ledger::NotReversible)
  end

  it "conflicts when the same key is used to reverse a different earn" do
    other = Ledger::Earn.call(account_id: account.id, amount: 100, idempotency_key: "e2").entry
    reverse(10)

    expect { reverse(10, entry: other) }.to raise_error(Ledger::IdempotencyConflict)
    expect(account.reload.balance).to eq 190
  end

  it "replays a default-amount reverse without reversing twice" do
    first = reverse
    replay = reverse

    expect(replay.created).to be false
    expect(replay.entry.id).to eq first.entry.id
    expect(account.reload.balance).to eq 0
  end

  it "writes no rows when a reverse is rejected" do
    expect { reverse(101) }.to raise_error(Ledger::ExceedsReversible)

    expect(LedgerEntry.where(entry_type: "reverse")).to be_empty
    expect(BatchAllocation.count).to eq 0
    expect(earn.batch.reload.remaining).to eq 100
    expect(account.reload.balance).to eq 100
  end
end
