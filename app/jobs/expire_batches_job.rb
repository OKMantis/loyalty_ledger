class ExpireBatchesJob < ApplicationJob
  def perform
    Batch.where("remaining > 0 AND expires_at <= ?", Time.current).distinct.pluck(:account_id).each do |id|
      # One transaction per account so a failure never rolls back the others.
      ApplicationRecord.transaction { Ledger::Expire.call(Account.lock.find(id)) }
    end
  end
end
