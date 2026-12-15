module Ledger
  # Audit tie-out: proves cached balances and batch remainders equal the immutable ledger.
  # Each check is one aggregate query returning only mismatching rows.
  module Reconcile
    CHECKS = {
      "check 1" => [ <<~SQL, ->(r) { "account #{r['id']}: balance #{r['balance']} != sum(entries) #{r['total']}" } ],
        SELECT a.id, a.balance, COALESCE(SUM(e.amount), 0) AS total
        FROM accounts a LEFT JOIN ledger_entries e ON e.account_id = a.id
        GROUP BY a.id HAVING a.balance <> COALESCE(SUM(e.amount), 0)
      SQL
      "check 2" => [ <<~SQL, ->(r) { "account #{r['id']}: balance #{r['balance']} != sum(batches.remaining) #{r['total']}" } ],
        SELECT a.id, a.balance, COALESCE(SUM(b.remaining), 0) AS total
        FROM accounts a LEFT JOIN batches b ON b.account_id = a.id
        GROUP BY a.id HAVING a.balance <> COALESCE(SUM(b.remaining), 0)
      SQL
      "check 3" => [ <<~SQL, ->(r) { "batch #{r['id']}: remaining #{r['remaining']} != original #{r['original']} - allocations #{r['total']}" } ],
        SELECT b.id, b.remaining, b.original, COALESCE(SUM(al.amount), 0) AS total
        FROM batches b LEFT JOIN batch_allocations al ON al.batch_id = b.id
        GROUP BY b.id HAVING b.remaining <> b.original - COALESCE(SUM(al.amount), 0)
      SQL
      "check 4" => [ <<~SQL, ->(r) { "entry #{r['id']}: -amount #{r['neg']} != sum(allocations) #{r['total']}" } ],
        SELECT e.id, -e.amount AS neg, COALESCE(SUM(al.amount), 0) AS total
        FROM ledger_entries e LEFT JOIN batch_allocations al ON al.ledger_entry_id = e.id
        WHERE e.entry_type <> 'earn'
        GROUP BY e.id HAVING -e.amount <> COALESCE(SUM(al.amount), 0)
      SQL
      "check 5" => [ <<~SQL, ->(r) { "allocation #{r['id']}: entry #{r['entry_id']} hits batch #{r['batch_id']} of the wrong account or earn" } ],
        SELECT al.id, e.id AS entry_id, b.id AS batch_id
        FROM batch_allocations al
        JOIN ledger_entries e ON e.id = al.ledger_entry_id
        JOIN batches b ON b.id = al.batch_id
        WHERE b.account_id <> e.account_id
           OR (e.entry_type = 'reverse' AND b.earn_entry_id <> e.reversed_entry_id)
      SQL
      "check 6" => [ <<~SQL, ->(r) { "earn entry #{r['id']}: #{r['batches']} batches, original #{r['original']} != amount #{r['amount']}" } ]
        SELECT e.id, e.amount, COUNT(b.id) AS batches, MAX(b.original) AS original
        FROM ledger_entries e LEFT JOIN batches b ON b.earn_entry_id = e.id
        WHERE e.entry_type = 'earn'
        GROUP BY e.id HAVING COUNT(b.id) <> 1 OR MAX(b.original) <> e.amount
      SQL
    }.freeze

    def self.call
      connection = ApplicationRecord.connection
      # Rails refuses to set isolation inside an open transaction (transactional specs).
      return run(connection) if connection.transaction_open?

      connection.transaction(isolation: :repeatable_read) do
        connection.execute("SET TRANSACTION READ ONLY")
        run(connection)
      end
    end

    def self.run(connection)
      CHECKS.flat_map do |name, (sql, describe)|
        connection.select_all(sql).map { |row| "#{name}: #{describe.call(row)}" }
      end
    end
    private_class_method :run
  end
end
