module Ledger
  # Shared write path: lock the account, replay or reject a known idempotency
  # key, otherwise yield the locked account to the caller's block.
  module Write
    def self.call(account_id:, idempotency_key:, expect:)
      ApplicationRecord.transaction do
        account = Account.lock.find(account_id)
        existing = LedgerEntry.find_by(idempotency_key: idempotency_key)
        if existing
          replay(existing, account_id, expect)
        else
          Result.new(yield(account), true)
        end
      end
    rescue ActiveRecord::RecordNotUnique
      # Same key raced in via another account. The transaction is already aborted, so re-read outside it.
      replay(LedgerEntry.find_by!(idempotency_key: idempotency_key), account_id, expect)
    end

    def self.replay(existing, account_id, expect)
      same = existing.account_id == account_id.to_i &&
             expect.all? { |attribute, value| existing.public_send(attribute) == value }
      raise IdempotencyConflict, "idempotency_key already used with different parameters" unless same

      Result.new(existing, false)
    end
  end
end
