FactoryBot.define do
  factory :batch do
    account
    earn_entry { association :ledger_entry, account: account }
    original { 100 }
    remaining { 100 }
    expires_at { 1.year.from_now }
  end
end
