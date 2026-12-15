module Ledger
  module Reverse
    def self.call(entry_id:, idempotency_key:, amount: nil, reference_id: nil)
      earn = LedgerEntry.find(entry_id)
      raise NotReversible, "only earn entries can be reversed" unless earn.entry_type == "earn"

      amount ||= earn.amount
      Write.call(account_id: earn.account_id, idempotency_key: idempotency_key,
                 expect: { entry_type: "reverse", amount: -amount, reversed_entry_id: earn.id }) do |account|
        Expire.call(account)
        # Re-read after expiry under the lock; a pre-lock load could be stale.
        batch = earn.batch.reload
        raise ExceedsReversible, "amount exceeds the unspent part of the earn" if amount > batch.remaining

        entry = account.ledger_entries.create!(entry_type: "reverse", amount: -amount, reversed_entry: earn,
                                               idempotency_key: idempotency_key, reference_id: reference_id)
        batch.update!(remaining: batch.remaining - amount)
        BatchAllocation.create!(ledger_entry: entry, batch: batch, amount: amount)
        account.update!(balance: account.balance - amount)
        entry
      end
    end
  end
end
