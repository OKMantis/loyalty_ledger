module RequestHelpers
  def auth_headers
    { "Authorization" => "Bearer #{ENV.fetch("LEDGER_API_KEY")}" }
  end

  def json
    JSON.parse(response.body)
  end
end

RSpec.configure { |config| config.include RequestHelpers, type: :request }
