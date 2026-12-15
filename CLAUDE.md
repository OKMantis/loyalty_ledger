# loyalty_ledger

Rails 8.1 API-only points/cashback ledger. README.md is the API doc; the design spec is `docs/superpowers/specs/2026-12-08-loyalty-ledger-design.md`.

## Ledger rules

- Every write goes through `Ledger::Write.call(account_id:, idempotency_key:, expect:)` (row lock, then idempotency check, then your block). `expect:` is what a replay must match, or it raises `IdempotencyConflict`.
- `ledger_entries` and `batch_allocations` are append-only: DB triggers reject UPDATE/DELETE. Correct with an offsetting entry, never an edit.
- The cached `accounts.balance` and `batches.remaining` change only while holding the account lock.
- Amounts are bigint integers, never floats. The API caps `amount` at 1..10**12 (`ApplicationController::MAX_AMOUNT`).
- Expiry time is bound from Ruby (`Time.current` or a `now:` argument), never SQL `now()`, so `travel_to` works in specs.
- `bin/rails ledger:reconcile` must exit clean (it exits 1 on any mismatch).

## Code layout

- Services live in `app/services/ledger/`, one error class per file (Zeitwerk). `Ledger::Error` subclasses render as `{error, message}`.
- Controllers validate input (`require_amount!`, `require_key!`, `optional_time!`) before calling a service.

## Database

- Schema is `db/structure.sql` (triggers), not `schema.rb`. Needs PostgreSQL 17; a local server on 5432 may be older, so run with `PGPORT` pointing at a 17 server.
- Timestamps are `timestamptz`.

## Tests

- RSpec + FactoryBot. Commit TDD steps as `red:` / `green:` / `refactor:`.
- Constraint and trigger specs wrap the failing statement in `expect_db_rejection(ErrorClass) { ... }` (a savepoint).
- Non-transactional specs (concurrency) `TRUNCATE accounts, ledger_entries, batches, batch_allocations RESTART IDENTITY` in one statement.
