class AddAppendOnlyTriggers < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      CREATE FUNCTION ledger_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        RAISE EXCEPTION '% is append-only', TG_TABLE_NAME;
      END $$;

      CREATE FUNCTION ledger_frozen_columns() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF TG_OP = 'DELETE' THEN
          RAISE EXCEPTION '% rows are append-only except cached totals', TG_TABLE_NAME;
        END IF;
        IF to_jsonb(NEW) - '{balance,remaining,updated_at}'::text[]
           IS DISTINCT FROM to_jsonb(OLD) - '{balance,remaining,updated_at}'::text[] THEN
          RAISE EXCEPTION '% rows are append-only except cached totals', TG_TABLE_NAME;
        END IF;
        RETURN NEW;
      END $$;

      CREATE TRIGGER ledger_entries_append_only BEFORE UPDATE OR DELETE ON ledger_entries
        FOR EACH ROW EXECUTE FUNCTION ledger_append_only();
      CREATE TRIGGER batch_allocations_append_only BEFORE UPDATE OR DELETE ON batch_allocations
        FOR EACH ROW EXECUTE FUNCTION ledger_append_only();
      CREATE TRIGGER accounts_frozen_columns BEFORE UPDATE OR DELETE ON accounts
        FOR EACH ROW EXECUTE FUNCTION ledger_frozen_columns();
      CREATE TRIGGER batches_frozen_columns BEFORE UPDATE OR DELETE ON batches
        FOR EACH ROW EXECUTE FUNCTION ledger_frozen_columns();
    SQL
  end

  def down
    execute <<~SQL
      DROP TRIGGER batches_frozen_columns ON batches;
      DROP TRIGGER accounts_frozen_columns ON accounts;
      DROP TRIGGER batch_allocations_append_only ON batch_allocations;
      DROP TRIGGER ledger_entries_append_only ON ledger_entries;
      DROP FUNCTION ledger_frozen_columns();
      DROP FUNCTION ledger_append_only();
    SQL
  end
end
