module Ledger
  class NotReversible < Error
    def code = :not_reversible
  end
end
