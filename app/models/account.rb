class Account < ApplicationRecord
  has_many :ledger_entries
  has_many :batches
end
