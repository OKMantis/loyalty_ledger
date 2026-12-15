require "rails_helper"

RSpec.describe "redeem", type: :request do
  let(:account) { create(:account) }

  before { Ledger::Earn.call(account_id: account.id, amount: 100, idempotency_key: "e1") }

  def redeem(amount, key: "r1")
    post "/accounts/#{account.id}/redeem", params: { amount: amount, idempotency_key: key },
                                           as: :json, headers: auth_headers
  end

  it "redeems with 201 and replays with 200 and an identical body" do
    redeem(30)
    expect(response).to have_http_status(:created)
    expect(json).to include("entry_type" => "redeem", "amount" => -30)
    first = json

    redeem(30)
    expect(response).to have_http_status(:ok)
    expect(json).to eq first
    expect(account.reload.balance).to eq 70
  end

  it "returns 422 insufficient_balance when over balance" do
    redeem(101)
    expect(response).to have_http_status(:unprocessable_content)
    expect(json["error"]).to eq "insufficient_balance"
    expect(account.reload.balance).to eq 100
  end

  it "returns 422 for a non-integer amount" do
    redeem("10.5")
    expect(response).to have_http_status(:unprocessable_content)
    expect(json["error"]).to eq "invalid_params"
  end
end
