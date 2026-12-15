require "rails_helper"

RSpec.describe "reverse", type: :request do
  let(:account) { create(:account) }
  let!(:earn) { Ledger::Earn.call(account_id: account.id, amount: 100, idempotency_key: "e1").entry }

  def reverse(params, id: earn.id)
    post "/entries/#{id}/reverse", params: params, as: :json, headers: auth_headers
  end

  it "reverses with 201 and replays with 200" do
    reverse({ amount: 40, idempotency_key: "k1" })
    expect(response).to have_http_status(:created)
    expect(json).to include("entry_type" => "reverse", "amount" => -40, "reversed_entry_id" => earn.id)

    reverse({ amount: 40, idempotency_key: "k1" })
    expect(response).to have_http_status(:ok)
    expect(account.reload.balance).to eq 60
  end

  it "defaults to the full amount" do
    reverse({ idempotency_key: "k1" })
    expect(json["amount"]).to eq(-100)
  end

  it "returns 422 exceeds_reversible" do
    reverse({ amount: 101, idempotency_key: "k1" })
    expect(response).to have_http_status(:unprocessable_content)
    expect(json["error"]).to eq "exceeds_reversible"
  end

  it "returns 422 invalid_params for a bad amount" do
    reverse({ amount: "10.5", idempotency_key: "k1" })
    expect(json["error"]).to eq "invalid_params"
  end

  it "returns 422 not_reversible for a non-earn entry" do
    redeem = Ledger::Redeem.call(account_id: account.id, amount: 10, idempotency_key: "r1").entry
    reverse({ idempotency_key: "k1" }, id: redeem.id)
    expect(response).to have_http_status(:unprocessable_content)
    expect(json["error"]).to eq "not_reversible"
  end

  it "returns 404 not_found for a missing entry" do
    reverse({ idempotency_key: "k1" }, id: 0)
    expect(response).to have_http_status(:not_found)
    expect(json["error"]).to eq "not_found"
  end

  it "replays a default-amount reverse with 200 and created false" do
    reverse({ idempotency_key: "k1" })
    expect(response).to have_http_status(:created)

    reverse({ idempotency_key: "k1" })
    expect(response).to have_http_status(:ok)
    expect(json["amount"]).to eq(-100)
    expect(account.reload.balance).to eq 0
  end

  it "returns 409 idempotency_conflict for the same key with a different amount" do
    reverse({ amount: 40, idempotency_key: "k1" })
    reverse({ amount: 41, idempotency_key: "k1" })
    expect(response).to have_http_status(:conflict)
    expect(json["error"]).to eq "idempotency_conflict"
  end

  it "returns 409 when the key was used to reverse a different earn" do
    other = Ledger::Earn.call(account_id: account.id, amount: 100, idempotency_key: "e2").entry
    reverse({ amount: 10, idempotency_key: "k1" })
    reverse({ amount: 10, idempotency_key: "k1" }, id: other.id)
    expect(response).to have_http_status(:conflict)
  end

  it "writes no rows when the reverse is rejected" do
    expect { reverse({ amount: 101, idempotency_key: "k1" }) }.not_to change { [ LedgerEntry.count, BatchAllocation.count ] }
  end
end
