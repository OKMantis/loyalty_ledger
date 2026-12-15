class Batch < ApplicationRecord
  belongs_to :account
  belongs_to :earn_entry, class_name: "LedgerEntry"
end
