require "rails_helper"

RSpec.describe Ledger::Reconcile do
  include ActiveSupport::Testing::TimeHelpers

  let(:conn) { ActiveRecord::Base.connection }
  let(:alice) { create(:account) }
  let(:bob) { create(:account, :cashback) }
  let!(:earn_a) { Ledger::Earn.call(account_id: alice.id, amount: 100, idempotency_key: "a1", expires_at: 1.day.from_now).entry }
  let!(:earn_a2) { Ledger::Earn.call(account_id: alice.id, amount: 50, idempotency_key: "a2", expires_at: 1.year.from_now).entry }
  let!(:earn_b) { Ledger::Earn.call(account_id: bob.id, amount: 500, idempotency_key: "b1", expires_at: 1.year.from_now).entry }

  def disable_triggers(*tables)
    tables.each { |t| conn.execute("ALTER TABLE #{t} DISABLE TRIGGER USER") }
  end

  it "is clean after a mixed scenario" do
    Ledger::Redeem.call(account_id: alice.id, amount: 60, idempotency_key: "r1")
    Ledger::Reverse.call(entry_id: earn_b.id, amount: 100, idempotency_key: "v1")
    Ledger::Redeem.call(account_id: bob.id, amount: 50, idempotency_key: "r2")
    travel_to(2.days.from_now) { ExpireBatchesJob.perform_now }
    expect(LedgerEntry.where(entry_type: "expire")).to exist
    expect(described_class.call).to eq([])
  end

  it "flags a tampered account balance (checks 1 and 2)" do
    alice.update_columns(balance: alice.balance + 10)
    result = described_class.call
    expect(result).to include(a_string_matching(/check 1.*account #{alice.id}\b/), a_string_matching(/check 2.*account #{alice.id}\b/))
  end

  it "flags a tampered batch remainder (checks 2 and 3)" do
    batch = earn_a2.batch
    batch.update_columns(remaining: batch.remaining - 1)
    result = described_class.call
    expect(result).to include(a_string_matching(/check 2.*account #{alice.id}\b/), a_string_matching(/check 3.*batch #{batch.id}\b/))
  end

  context "with append-only triggers disabled" do
    before do
      Ledger::Redeem.call(account_id: alice.id, amount: 30, idempotency_key: "r1")
      disable_triggers(:batch_allocations, :ledger_entries, :batches)
    end

    it "flags an allocation that no longer matches its entry (check 4)" do
      allocation = BatchAllocation.first
      conn.execute("UPDATE batch_allocations SET amount = amount + 1 WHERE id = #{allocation.id}")
      expect(described_class.call).to include(a_string_matching(/check 4.*entry #{allocation.ledger_entry_id}\b/))
    end

    it "flags an allocation hitting another account's batch (check 5)" do
      allocation = BatchAllocation.first
      conn.execute("UPDATE batch_allocations SET batch_id = #{earn_b.batch.id} WHERE id = #{allocation.id}")
      expect(described_class.call).to include(a_string_matching(/check 5.*allocation #{allocation.id}\b/))
    end

    it "flags a reverse allocation hitting another batch of the same account (check 5)" do
      Ledger::Reverse.call(entry_id: earn_a.id, amount: 10, idempotency_key: "v1")
      allocation = BatchAllocation.joins(:ledger_entry).find_by!(ledger_entries: { entry_type: "reverse" })
      conn.execute("UPDATE batch_allocations SET batch_id = #{earn_a2.batch.id} WHERE id = #{allocation.id}")
      expect(described_class.call).to include(a_string_matching(/check 5.*allocation #{allocation.id}\b/))
    end

    it "flags an earn without a batch (check 6)" do
      fresh = Ledger::Earn.call(account_id: alice.id, amount: 7, idempotency_key: "a3").entry
      conn.execute("DELETE FROM batches WHERE id = #{fresh.batch.id}")
      expect(described_class.call).to include(a_string_matching(/check 6.*earn entry #{fresh.id}\b/))
    end
  end

  context "with batches trigger disabled (check 6 original mismatch)" do
    it "flags a batch whose original differs from its earn amount" do
      disable_triggers(:batches)
      conn.execute("UPDATE batches SET original = original + 1, remaining = remaining + 1 WHERE id = #{earn_b.batch.id}")
      expect(described_class.call).to include(a_string_matching(/check 6.*earn entry #{earn_b.id}\b.*original 501 != amount 500/))
    end
  end
end
