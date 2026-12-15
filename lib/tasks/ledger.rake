namespace :ledger do
  desc "Expire all due batches"
  task expire: :environment do
    ExpireBatchesJob.perform_now
  end

  desc "Verify cached balances and batch remainders against the ledger; exit 1 on mismatch"
  task reconcile: :environment do
    discrepancies = Ledger::Reconcile.call
    if discrepancies.any?
      puts discrepancies
      exit 1
    end
    puts "ledger reconciled: #{Account.count} accounts, #{Batch.count} batches"
  end
end
