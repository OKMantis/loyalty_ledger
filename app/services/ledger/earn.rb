module Ledger
  module Earn
    def self.call(account_id:, amount:, idempotency_key:, reference_id: nil, expires_at: nil)
      Write.call(account_id: account_id, idempotency_key: idempotency_key,
                 expect: { entry_type: "earn", amount: amount }) do |account|
        raise InvalidParams, "balance would exceed the maximum" if account.balance + amount > 2**63 - 1

        entry = account.ledger_entries.create!(entry_type: "earn", amount: amount,
                                               idempotency_key: idempotency_key, reference_id: reference_id)
        account.batches.create!(earn_entry: entry, original: amount, remaining: amount,
                                expires_at: expires_at || 12.months.from_now)
        account.update!(balance: account.balance + amount)
        entry
      end
    end
  end
end
