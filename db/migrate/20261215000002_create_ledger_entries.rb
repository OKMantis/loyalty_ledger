class CreateLedgerEntries < ActiveRecord::Migration[8.1]
  def change
    create_table :ledger_entries do |t|
      t.references :account, null: false, foreign_key: true
      t.string :entry_type, null: false
      t.bigint :amount, null: false
      t.string :idempotency_key, null: false
      t.string :reference_id
      t.references :reversed_entry, foreign_key: { to_table: :ledger_entries }
      t.datetime :created_at, null: false
      t.index :idempotency_key, unique: true
      t.check_constraint "entry_type IN ('earn', 'redeem', 'expire', 'reverse')", name: "ledger_entries_type_check"
      t.check_constraint "(entry_type = 'earn' AND amount > 0) OR (entry_type <> 'earn' AND amount < 0)",
                         name: "ledger_entries_sign_check"
      t.check_constraint "(entry_type = 'reverse') = (reversed_entry_id IS NOT NULL)",
                         name: "ledger_entries_reversal_check"
    end
  end
end
