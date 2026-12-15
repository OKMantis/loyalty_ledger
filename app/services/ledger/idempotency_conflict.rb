module Ledger
  class IdempotencyConflict < Error
    def code = :idempotency_conflict
    def status = 409
  end
end
