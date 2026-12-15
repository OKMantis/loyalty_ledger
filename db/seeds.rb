# Idempotent demo accounts for the README curl example.
%w[points usd_cents].each do |unit|
  account = Account.find_or_create_by!(member_ref: "demo-member", unit: unit)
  puts "#{unit} account id: #{account.id}"
end
