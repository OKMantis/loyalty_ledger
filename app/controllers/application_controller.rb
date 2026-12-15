class ApplicationController < ActionController::API
  MAX_AMOUNT = 10**12 # one trillion units; keeps sums well inside bigint

  before_action :authenticate!

  rescue_from Ledger::Error do |error|
    render_error(error.code, error.message, error.status)
  end
  rescue_from ActiveRecord::RecordNotFound do
    render_error(:not_found, "not found", :not_found)
  end
  rescue_from ActionDispatch::Http::Parameters::ParseError do
    render_error(:invalid_params, "malformed request body", :unprocessable_content)
  end

  private

  def authenticate!
    key = ENV.fetch("LEDGER_API_KEY", "")
    token = request.authorization.to_s.delete_prefix("Bearer ")
    return if key.present? && ActiveSupport::SecurityUtils.secure_compare(token, key)

    render_error(:unauthorized, "missing or invalid API key", :unauthorized)
  end

  def render_error(code, message, status)
    render json: { error: code, message: message }, status: status
  end

  def require_amount!(value)
    return value if value.is_a?(Integer) && value.between?(1, MAX_AMOUNT)

    raise Ledger::InvalidParams, "amount must be a positive integer"
  end

  def require_key!(value)
    return value if value.is_a?(String) && value.length.between?(1, 255) && !value.start_with?("expire:")

    raise Ledger::InvalidParams, "idempotency_key must be 1-255 characters and not start with 'expire:'"
  end

  def optional_string!(value, max: 255)
    return if value.nil?
    return value if value.is_a?(String) && value.length <= max

    raise Ledger::InvalidParams, "must be a string of at most #{max} characters"
  end

  def optional_time!(value)
    return if value.nil?

    time = Time.iso8601(value) if value.is_a?(String)
    return time if time && time > Time.current && time <= 100.years.from_now

    raise Ledger::InvalidParams, "expires_at must be an ISO8601 time in the future (within 100 years)"
  rescue ArgumentError
    raise Ledger::InvalidParams, "expires_at must be an ISO8601 time in the future (within 100 years)"
  end
end
