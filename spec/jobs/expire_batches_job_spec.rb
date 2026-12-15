require "rails_helper"
require "rake"

RSpec.describe ExpireBatchesJob do
  include ActiveSupport::Testing::TimeHelpers

  let!(:accounts) { create_list(:account, 2) }

  before do
    accounts.each_with_index do |account, i|
      Ledger::Earn.call(account_id: account.id, amount: 100 + i, idempotency_key: "e#{i}", expires_at: 1.day.from_now)
      Ledger::Redeem.call(account_id: account.id, amount: 1, idempotency_key: "r#{i}")
    end
  end

  it "expires each account's due batches once and is idempotent" do
    travel_to(2.days.from_now) do
      described_class.perform_now

      expect(LedgerEntry.where(entry_type: "expire").order(:account_id).pluck(:amount)).to eq [ -99, -100 ]
      expect(Batch.pluck(:remaining)).to all(eq 0)
      expect(BatchAllocation.where(ledger_entry: LedgerEntry.where(entry_type: "expire")).count).to eq 2
      expect(accounts.map { |a| a.reload.balance }).to eq [ 0, 0 ]

      expect { described_class.perform_now }.not_to change(LedgerEntry, :count)
    end
  end

  it "runs from rake ledger:expire" do
    Rails.application.load_tasks unless Rake::Task.task_defined?("ledger:expire")
    travel_to(2.days.from_now) do
      Rake::Task["ledger:expire"].invoke
      Rake::Task["ledger:expire"].reenable
      expect(LedgerEntry.where(entry_type: "expire").count).to eq 2
    end
  end

  it "keeps the work already done for earlier accounts when a later account fails" do
    done = []
    allow(Ledger::Expire).to receive(:call).and_wrap_original do |original, account, **opts|
      raise "boom" if done.any?

      done << account.id
      original.call(account, **opts)
    end

    travel_to(2.days.from_now) do
      expect { described_class.perform_now }.to raise_error("boom")

      expect(LedgerEntry.where(entry_type: "expire").pluck(:account_id)).to eq done
      expect(Account.find(done.first).balance).to eq 0
    end
  end
end
