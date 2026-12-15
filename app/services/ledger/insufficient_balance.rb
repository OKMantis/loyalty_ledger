module Ledger
  class InsufficientBalance < Error
    def code = :insufficient_balance
  end
end
