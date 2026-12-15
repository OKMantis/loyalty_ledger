class BatchAllocation < ApplicationRecord
  belongs_to :ledger_entry
  belongs_to :batch
end
