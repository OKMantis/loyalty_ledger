require "rails_helper"

RSpec.describe "rake ledger:reconcile" do
  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("ledger:reconcile")
    Rake::Task["ledger:reconcile"].reenable
  end

  it "prints a summary when clean" do
    account = create(:account)
    Ledger::Earn.call(account_id: account.id, amount: 10, idempotency_key: "k")
    expect { Rake::Task["ledger:reconcile"].invoke }.to output(/ledger reconciled: 1 accounts, 1 batches/).to_stdout
  end

  it "exits 1 and prints discrepancies when tampered" do
    account = create(:account)
    Ledger::Earn.call(account_id: account.id, amount: 10, idempotency_key: "k")
    account.update_columns(balance: 99)
    expect { Rake::Task["ledger:reconcile"].invoke }
      .to output(/check 1/).to_stdout.and raise_error(SystemExit) { |e| expect(e.status).to eq 1 }
  end
end
