require "rails_helper"

RSpec.describe "earn and balance", type: :request do
  let(:account) { create(:account) }
  let(:body) { { amount: 100, idempotency_key: "k1" } }

  it "earns with 201, replays with 200 and an identical body, and reports balance" do
    post "/accounts/#{account.id}/earn", params: body, as: :json, headers: auth_headers
    expect(response).to have_http_status(:created)
    expect(json["amount"]).to eq 100
    first = json

    post "/accounts/#{account.id}/earn", params: body, as: :json, headers: auth_headers
    expect(response).to have_http_status(:ok)
    expect(json).to eq first

    get "/accounts/#{account.id}/balance", headers: auth_headers
    expect(json).to eq("account_id" => account.id, "unit" => "points", "balance" => 100)
  end

  it "returns 409 for a mismatched replay" do
    post "/accounts/#{account.id}/earn", params: body, as: :json, headers: auth_headers
    post "/accounts/#{account.id}/earn", params: body.merge(amount: 5), as: :json, headers: auth_headers
    expect(response).to have_http_status(:conflict)
    expect(json["error"]).to eq "idempotency_conflict"
  end

  it "returns 404 for an unknown account" do
    post "/accounts/0/earn", params: body, as: :json, headers: auth_headers
    expect(response).to have_http_status(:not_found)
    expect(json["error"]).to eq "not_found"
  end
end
