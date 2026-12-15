require "rails_helper"

RSpec.describe "database constraints" do
  let(:account) { create(:account) }

  def entry(**attrs)
    LedgerEntry.insert!({ account_id: account.id, entry_type: "earn", amount: 5,
                          idempotency_key: SecureRandom.hex, created_at: Time.current }.merge(attrs))
  end

  it "rejects a negative account balance" do
    expect_db_rejection(ActiveRecord::CheckViolation) { account.update_columns(balance: -1) }
  end

  it "rejects an unknown unit" do
    expect_db_rejection(ActiveRecord::CheckViolation) { create(:account, unit: "eur") }
  end

  describe "batches.remaining" do
    let(:batch) { create(:batch, account: account, original: 100, remaining: 100) }

    it("rejects negative") { expect_db_rejection(ActiveRecord::CheckViolation) { batch.update_columns(remaining: -1) } }
    it("rejects original of zero") do
      expect_db_rejection(ActiveRecord::CheckViolation) { create(:batch, account: account, original: 0, remaining: 0) }
    end
    it "stores expires_at as timestamptz" do
      expect(Batch.columns_hash["expires_at"].sql_type).to match(/with time zone/)
    end
    it("rejects above original") { expect_db_rejection(ActiveRecord::CheckViolation) { batch.update_columns(remaining: 101) } }
  end

  describe "ledger_entries sign and reversal checks" do
    it("rejects negative earn") { expect_db_rejection(ActiveRecord::CheckViolation) { entry(entry_type: "earn", amount: -5) } }
    it("rejects positive redeem") { expect_db_rejection(ActiveRecord::CheckViolation) { entry(entry_type: "redeem", amount: 5) } }
    it "rejects reverse without reversed_entry_id" do
      expect_db_rejection(ActiveRecord::CheckViolation) { entry(entry_type: "reverse", amount: -5, reversed_entry_id: nil) }
    end
    it "rejects earn with reversed_entry_id" do
      earn = create(:ledger_entry, account: account)
      expect_db_rejection(ActiveRecord::CheckViolation) { entry(entry_type: "earn", reversed_entry_id: earn.id) }
    end
  end

  it "rejects a zero batch_allocation amount" do
    allocation = build(:batch_allocation, amount: 0)
    expect_db_rejection(ActiveRecord::CheckViolation) { allocation.save! }
  end

  it "rejects a duplicate idempotency_key" do
    create(:ledger_entry, account: account, idempotency_key: "dup")
    expect_db_rejection(ActiveRecord::RecordNotUnique) { entry(idempotency_key: "dup") }
  end

  it "rejects a duplicate (member_ref, unit)" do
    expect_db_rejection(ActiveRecord::RecordNotUnique) { create(:account, member_ref: account.member_ref) }
  end
end
