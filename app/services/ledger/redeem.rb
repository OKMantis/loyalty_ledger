module Ledger
  class Redeem
    def self.call(account_id:, amount:, idempotency_key:, reference_id: nil)
      Write.call(account_id: account_id, idempotency_key: idempotency_key,
                 expect: { entry_type: "redeem", amount: -amount }) do |account|
        new.redeem(account, amount, idempotency_key, reference_id)
      end
    end

    def redeem(account, amount, idempotency_key, reference_id)
      now = Time.current
      Expire.call(account, now: now)
      # Load after expiry so expired batches (now remaining 0) are not counted.
      batches = account.batches.where("remaining > 0 AND expires_at > ?", now).order(:expires_at, :id).to_a
      raise InsufficientBalance, "amount exceeds available balance" if batches.sum(&:remaining) < amount

      entry = account.ledger_entries.create!(entry_type: "redeem", amount: -amount,
                                             idempotency_key: idempotency_key, reference_id: reference_id)
      allocate!(batches, entry, amount)
      account.update!(balance: account.balance - amount)
      entry
    end

    private

    # FIFO walk: take from each batch until the amount is covered.
    def allocate!(batches, entry, amount)
      left = amount
      batches.each do |batch|
        break if left.zero?

        take = [ batch.remaining, left ].min
        batch.update!(remaining: batch.remaining - take)
        BatchAllocation.create!(ledger_entry: entry, batch: batch, amount: take)
        left -= take
      end
    end
  end
end
