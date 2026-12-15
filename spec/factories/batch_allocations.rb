FactoryBot.define do
  factory :batch_allocation do
    batch
    ledger_entry { association :ledger_entry, account: batch.account, entry_type: "redeem", amount: -10 }
    amount { 10 }
  end
end
