FactoryBot.define do
  factory :account do
    sequence(:member_ref) { |n| "member-#{n}" }
    unit { "points" }

    trait(:cashback) { unit { "usd_cents" } }
  end
end
