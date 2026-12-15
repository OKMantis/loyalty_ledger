class LedgerEntry < ApplicationRecord
  belongs_to :account
  belongs_to :reversed_entry, class_name: "LedgerEntry", optional: true
  has_one :batch, foreign_key: :earn_entry_id
  has_many :batch_allocations

  def as_api_json
    slice(:id, :account_id, :entry_type, :amount, :idempotency_key, :reference_id, :reversed_entry_id, :created_at)
  end
end
