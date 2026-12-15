module Ledger
  class Error < StandardError
    def code = :invalid_params
    def status = 422
  end
end
