FactoryBot.define do
  factory :ledger_entry do
    account
    entry_type { "earn" }
    amount { 100 }
    sequence(:idempotency_key) { |n| "key-#{n}" }
  end
end
