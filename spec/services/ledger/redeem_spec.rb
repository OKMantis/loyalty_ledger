require "rails_helper"

RSpec.describe Ledger::Redeem do
  let(:account) { create(:account) }

  def earn(amount, key:, expires_at:)
    Ledger::Earn.call(account_id: account.id, amount: amount, idempotency_key: key, expires_at: expires_at)
  end

  def redeem(amount, key: "r1")
    described_class.call(account_id: account.id, amount: amount, idempotency_key: key)
  end

  let!(:batch_a) { earn(50, key: "a", expires_at: 1.month.from_now).entry.batch }
  let!(:batch_b) { earn(100, key: "b", expires_at: 6.months.from_now).entry.batch }

  it "draws FIFO by expiry across batches" do
    result = redeem(70)

    expect(result.created).to be true
    expect(result.entry).to have_attributes(entry_type: "redeem", amount: -70)
    expect(batch_a.reload.remaining).to eq 0
    expect(batch_b.reload.remaining).to eq 80
    allocations = result.entry.batch_allocations.order(:id).pluck(:batch_id, :amount)
    expect(allocations).to eq [ [ batch_a.id, 50 ], [ batch_b.id, 20 ] ]
    expect(account.reload.balance).to eq 80
  end

  it "rejects a redeem over the balance and writes nothing" do
    redeem(70)

    expect { redeem(81, key: "r2") }.to raise_error(Ledger::InsufficientBalance)
    expect(LedgerEntry.count).to eq 3
    expect(BatchAllocation.count).to eq 2
    expect(Batch.order(:id).pluck(:remaining)).to eq [ 0, 80 ]
    expect(account.reload.balance).to eq 80
  end

  it "replays the same key without redeeming twice" do
    first = redeem(70)
    second = redeem(70)

    expect(second.created).to be false
    expect(second.entry.id).to eq first.entry.id
    expect(account.reload.balance).to eq 80
  end

  it "raises IdempotencyConflict when the key belongs to an earn" do
    expect { redeem(10, key: "a") }.to raise_error(Ledger::IdempotencyConflict)
    expect(account.reload.balance).to eq 150
  end

  it "raises IdempotencyConflict when the same key is reused with a different amount" do
    redeem(10)

    expect { redeem(11) }.to raise_error(Ledger::IdempotencyConflict)
    expect(account.reload.balance).to eq 140
  end

  it "redeems exactly the full balance down to zero" do
    redeem(150)

    expect(account.reload.balance).to eq 0
    expect(Batch.pluck(:remaining)).to all(eq 0)
  end

  it "breaks an expires_at tie by batch id" do
    tie = 2.years.from_now
    first = earn(10, key: "t1", expires_at: tie).entry.batch
    second = earn(10, key: "t2", expires_at: tie).entry.batch
    redeem(50 + 100) # drain a and b
    redeem(5, key: "r2")

    expect(first.reload.remaining).to eq 5
    expect(second.reload.remaining).to eq 10
  end
end
