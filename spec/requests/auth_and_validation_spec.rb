require "rails_helper"

RSpec.describe "auth and validation", type: :request do
  let(:account) { create(:account) }
  let(:path) { "/accounts/#{account.id}/earn" }
  let(:body) { { amount: 100, idempotency_key: "k1" } }

  def post_earn(overrides)
    post path, params: body.merge(overrides), as: :json, headers: auth_headers
  end

  describe "auth" do
    it "rejects a missing header" do
      post path, params: body, as: :json
      expect(response).to have_http_status(:unauthorized)
      expect(json["error"]).to eq "unauthorized"
    end

    it "rejects a wrong token" do
      post path, params: body, as: :json, headers: { "Authorization" => "Bearer nope" }
      expect(response).to have_http_status(:unauthorized)
    end

    it "never authenticates against a blank key" do
      original = ENV["LEDGER_API_KEY"]
      ENV["LEDGER_API_KEY"] = ""
      post path, params: body, as: :json, headers: { "Authorization" => "Bearer " }
      expect(response).to have_http_status(:unauthorized)
    ensure
      ENV["LEDGER_API_KEY"] = original
    end
  end

  describe "validation" do
    [ "100", 10.5, "10.5", 0, -5, 2**63, 10**12 + 1, nil ].each do |amount|
      it "rejects amount #{amount.inspect}" do
        post_earn(amount: amount)
        expect(response).to have_http_status(:unprocessable_content)
        expect(json["error"]).to eq "invalid_params"
      end
    end

    it "rejects a missing amount" do
      post path, params: { idempotency_key: "k1" }, as: :json, headers: auth_headers
      expect(response).to have_http_status(:unprocessable_content)
    end

    [ "", "a" * 256, "expire:batch:1", nil ].each do |key|
      it "rejects idempotency_key #{key.to_s[0, 20].inspect}" do
        post_earn(idempotency_key: key)
        expect(response).to have_http_status(:unprocessable_content)
        expect(json["error"]).to eq "invalid_params"
      end
    end

    [ "yesterday", 1.day.ago.iso8601 ].each do |at|
      it "rejects expires_at #{at}" do
        post_earn(expires_at: at)
        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    it "rejects an expires_at far in the future" do
      post_earn(expires_at: "300000-01-01T00:00:00Z")
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["error"]).to eq "invalid_params"
    end

    it "rejects an earn that would overflow the balance" do
      account.update_columns(balance: (2**63) - 1)
      post_earn(amount: 1)
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["error"]).to eq "invalid_params"
    end

    it "rejects a non-string reference_id" do
      post_earn(reference_id: 123)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "rejects malformed JSON" do
      post path, params: '{"amount":', headers: auth_headers.merge("CONTENT_TYPE" => "application/json")
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["error"]).to eq "invalid_params"
    end

    it "ignores unknown params" do
      post_earn(balance: 999)
      expect(response).to have_http_status(:created)
      expect(account.reload.balance).to eq 100
    end
  end
end
