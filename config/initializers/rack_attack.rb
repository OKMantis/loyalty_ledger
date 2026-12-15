# Own store: Rails.cache is :null_store in test and would never count.
# ponytail: in-process counters; use a shared store (Redis) if running multiple processes.
Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new

Rack::Attack.throttle("writes/ip", limit: 60, period: 60) { |req| req.ip if req.post? }
Rack::Attack.throttle("req/ip", limit: 300, period: 60, &:ip)

Rack::Attack.throttled_responder = lambda do |_request|
  [ 429, { "content-type" => "application/json" },
    [ { error: "rate_limited", message: "Too many requests" }.to_json ] ]
end
