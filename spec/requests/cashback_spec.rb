require "rails_helper"

RSpec.describe "cashback account (usd_cents)", type: :request do
  let(:account) { create(:account, :cashback) }

  def earn(amount, key: "e1")
    post "/accounts/#{account.id}/earn", params: { amount: amount, idempotency_key: key },
                                         as: :json, headers: auth_headers
  end

  def balance
    get "/accounts/#{account.id}/balance", headers: auth_headers
    expect(json["balance"]).to be_a(Integer)
    json
  end

  it "earns, redeems and reverses in integer cents" do
    earn(1999)
    expect(response).to have_http_status(:created)
    expect(json["amount"]).to be_a(Integer)
    earn_id = json["id"]
    expect(balance).to include("unit" => "usd_cents", "balance" => 1999)

    post "/accounts/#{account.id}/redeem", params: { amount: 999, idempotency_key: "r1" },
                                           as: :json, headers: auth_headers
    expect(response).to have_http_status(:created)
    expect(json["amount"]).to eq(-999).and be_a(Integer)
    expect(balance).to include("unit" => "usd_cents", "balance" => 1000)

    post "/entries/#{earn_id}/reverse", params: { amount: 1000, idempotency_key: "v1" },
                                        as: :json, headers: auth_headers
    expect(response).to have_http_status(:created)
    expect(json["amount"]).to eq(-1000).and be_a(Integer)
    expect(balance).to include("unit" => "usd_cents", "balance" => 0)
  end

  [ 19.99, "19.99" ].each do |amount|
    it "rejects #{amount.inspect} with 422" do
      expect { earn(amount) }.not_to change(LedgerEntry, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["error"]).to eq "invalid_params"
    end
  end
end
