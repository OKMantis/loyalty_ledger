require "rails_helper"

RSpec.describe "append-only triggers" do
  def rejects_append_only(&block)
    expect_db_rejection(ActiveRecord::StatementInvalid) do
      block.call
    rescue ActiveRecord::StatementInvalid => e
      expect(e.message).to match(/append-only/)
      raise
    end
  end

  let(:allocation) { create(:batch_allocation) }

  it "freezes ledger_entries" do
    scope = LedgerEntry.where(id: allocation.ledger_entry_id)
    rejects_append_only { scope.update_all(amount: 1) }
    rejects_append_only { scope.delete_all }
  end

  it "freezes batch_allocations" do
    scope = BatchAllocation.where(id: allocation.id)
    rejects_append_only { scope.update_all(amount: 1) }
    rejects_append_only { scope.delete_all }
  end

  it "allows only balance changes on accounts" do
    scope = Account.where(id: allocation.batch.account_id)
    rejects_append_only { scope.update_all(unit: "usd_cents") }
    expect(scope.update_all(balance: 5)).to eq(1)
    rejects_append_only { scope.delete_all }
  end

  it "allows only remaining changes on batches" do
    scope = Batch.where(id: allocation.batch_id)
    rejects_append_only { scope.update_all(expires_at: 1.year.from_now) }
    rejects_append_only { scope.update_all(original: 200) }
    rejects_append_only { scope.update_all(account_id: create(:account).id) }
    expect(scope.update_all(remaining: 0)).to eq(1)
    rejects_append_only { scope.delete_all }
  end
end
