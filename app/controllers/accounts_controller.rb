class AccountsController < ApplicationController
  def earn
    permitted = params.permit(:amount, :idempotency_key, :reference_id, :expires_at)
    result = Ledger::Earn.call(
      account_id: params[:id],
      amount: require_amount!(permitted[:amount]),
      idempotency_key: require_key!(permitted[:idempotency_key]),
      reference_id: optional_string!(permitted[:reference_id]),
      expires_at: optional_time!(permitted[:expires_at])
    )
    render json: result.entry.as_api_json, status: result.created ? :created : :ok
  end

  def redeem
    permitted = params.permit(:amount, :idempotency_key, :reference_id)
    result = Ledger::Redeem.call(
      account_id: params[:id],
      amount: require_amount!(permitted[:amount]),
      idempotency_key: require_key!(permitted[:idempotency_key]),
      reference_id: optional_string!(permitted[:reference_id])
    )
    render json: result.entry.as_api_json, status: result.created ? :created : :ok
  end

  def balance
    account = Account.find(params[:id])
    render json: { account_id: account.id, unit: account.unit, balance: account.balance }
  end
end
