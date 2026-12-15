module Ledger
  # Caller must hold the account lock. Zeroes each due batch with one expire entry.
  module Expire
    def self.call(account, now: Time.current)
      due = account.batches.where("remaining > 0 AND expires_at <= ?", now).order(:id)
      due.map do |batch|
        entry = account.ledger_entries.create!(entry_type: "expire", amount: -batch.remaining,
                                               idempotency_key: "expire:batch:#{batch.id}")
        BatchAllocation.create!(ledger_entry: entry, batch: batch, amount: batch.remaining)
        account.update!(balance: account.balance - batch.remaining)
        batch.update!(remaining: 0)
        entry
      end
    end
  end
end
