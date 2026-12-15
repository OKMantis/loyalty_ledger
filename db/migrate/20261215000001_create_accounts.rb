class CreateAccounts < ActiveRecord::Migration[8.1]
  def change
    create_table :accounts do |t|
      t.string :member_ref, null: false
      t.string :unit, null: false
      t.bigint :balance, null: false, default: 0
      t.timestamps
      t.check_constraint "unit IN ('points', 'usd_cents')", name: "accounts_unit_check"
      t.check_constraint "balance >= 0", name: "accounts_balance_nonneg"
      t.index %i[member_ref unit], unique: true
    end
  end
end
