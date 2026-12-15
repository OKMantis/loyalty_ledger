namespace :ledger do
  desc "Expire all due batches"
  task expire: :environment do
    ExpireBatchesJob.perform_now
  end
end
