require "rails_helper"

RSpec.describe "rate limiting", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:account) { create(:account) }

  def earn(key)
    post "/accounts/#{account.id}/earn", params: { amount: 1, idempotency_key: key }, as: :json, headers: auth_headers
  end

  it "allows 60 writes a minute per IP, then returns 429 rate_limited" do
    freeze_time
    60.times { |i| earn("k#{i}"); expect(response).to have_http_status(:created) }

    earn("k60")
    expect(response).to have_http_status(:too_many_requests)
    expect(response.media_type).to eq "application/json"
    expect(json).to eq("error" => "rate_limited", "message" => "Too many requests")

    get "/accounts/#{account.id}/balance", headers: auth_headers
    expect(response).to have_http_status(:ok)
  end

  it "keeps a separate write bucket per IP" do
    freeze_time
    60.times { |i| earn("k#{i}") }

    post "/accounts/#{account.id}/earn", params: { amount: 1, idempotency_key: "other" }, as: :json,
                                         headers: auth_headers.merge("REMOTE_ADDR" => "10.9.8.7")
    expect(response).to have_http_status(:created)

    earn("k60")
    expect(response).to have_http_status(:too_many_requests)
  end
end
