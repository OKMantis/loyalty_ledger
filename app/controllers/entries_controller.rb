class EntriesController < ApplicationController
  def reverse
    permitted = params.permit(:amount, :idempotency_key, :reference_id)
    result = Ledger::Reverse.call(
      entry_id: params[:id],
      amount: (require_amount!(permitted[:amount]) unless permitted[:amount].nil?),
      idempotency_key: require_key!(permitted[:idempotency_key]),
      reference_id: optional_string!(permitted[:reference_id])
    )
    render json: result.entry.as_api_json, status: result.created ? :created : :ok
  end
end
