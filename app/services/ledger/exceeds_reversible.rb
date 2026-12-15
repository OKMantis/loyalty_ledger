module Ledger
  class ExceedsReversible < Error
    def code = :exceeds_reversible
  end
end
