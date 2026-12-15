class CreateBatches < ActiveRecord::Migration[8.1]
  def change
    create_table :batches do |t|
      t.references :account, null: false, foreign_key: true, index: false
      t.references :earn_entry, null: false, foreign_key: { to_table: :ledger_entries }, index: { unique: true }
      t.bigint :original, null: false
      t.bigint :remaining, null: false
      t.datetime :expires_at, null: false
      t.datetime :created_at, null: false
      t.index %i[account_id expires_at id]
      t.check_constraint "original > 0", name: "batches_original_positive"
      t.check_constraint "remaining >= 0 AND remaining <= original", name: "batches_remaining_range"
    end
  end
end
