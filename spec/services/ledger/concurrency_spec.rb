require "rails_helper"

RSpec.describe "Concurrent redeems" do
  self.use_transactional_tests = false

  let(:truncate) do
    "TRUNCATE accounts, ledger_entries, batches, batch_allocations RESTART IDENTITY"
  end

  before { ActiveRecord::Base.connection.execute(truncate) }
  after { ActiveRecord::Base.connection.execute(truncate) }

  # Fresh account per round so the race is hit repeatedly.
  def race_two_redeems(account)
    gate = Queue.new
    threads = Array.new(2) do
      Thread.new do
        gate.pop
        ActiveRecord::Base.connection_pool.with_connection do
          Ledger::Redeem.call(account_id: account.id, amount: 80, idempotency_key: SecureRandom.uuid)
        rescue StandardError => e
          e
        end
      end
    end
    2.times { gate << :go }
    threads.map(&:value)
  end

  it "lets only one of two simultaneous redeems spend the same points" do
    10.times do
      account = create(:account)
      Ledger::Earn.call(account_id: account.id, amount: 100, idempotency_key: SecureRandom.uuid,
                        expires_at: 1.month.from_now)

      outcomes = race_two_redeems(account)

      expect(outcomes.grep(Ledger::Result).size).to eq 1
      expect(outcomes.grep(Ledger::InsufficientBalance).size).to eq 1
      expect(outcomes.size).to eq 2
      expect(account.reload.balance).to eq 20
      expect(account.ledger_entries.sum(:amount)).to eq 20
      expect(account.batches.sum(:remaining)).to eq 20
      expect(Ledger::Reconcile.call).to eq([])
    end
  end

  it "runs reconcile in a read-only repeatable read transaction" do
    probe = "SELECT current_setting('transaction_isolation') AS iso, current_setting('transaction_read_only') AS ro"
    stub_const("Ledger::Reconcile::CHECKS", { "probe" => [ probe, ->(r) { "#{r['iso']}/#{r['ro']}" } ] })
    expect(Ledger::Reconcile.call).to eq([ "probe: repeatable read/on" ])
  end
end
