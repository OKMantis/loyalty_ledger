class CreateBatchAllocations < ActiveRecord::Migration[8.1]
  def change
    create_table :batch_allocations do |t|
      t.references :ledger_entry, null: false, foreign_key: true
      t.references :batch, null: false, foreign_key: true
      t.bigint :amount, null: false
      t.datetime :created_at, null: false
      t.check_constraint "amount > 0", name: "batch_allocations_amount_positive"
    end
  end
end
