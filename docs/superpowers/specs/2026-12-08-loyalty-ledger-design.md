# loyalty-ledger — design

Date: 2026-12-08 · Branch: `feature/loyalty-ledger`

## Intent

A portfolio piece for a job application. It shows a reviewer that the author can build the part of a loyalty platform that has to be exactly right (a points and cashback ledger), with the rules enforced by the database, proven by tests written first, and checked by an audit tie-out. Timebox: one weekend. No features beyond this document.

## Goals

- Four JSON endpoints: earn, redeem, reverse, balance.
- Every rule below is covered by a spec written **before** its implementation. The git history shows `red:` → `green:` → `refactor:` commits.
- Integrity is enforced in Postgres (CHECK constraints, row locks, append-only triggers), not only in Ruby.
- `rake ledger:reconcile` ties the cached numbers back to the immutable ledger and exits non-zero on any mismatch.
- Specs run in GitHub Actions against a real Postgres.
- The README is under one page.

## Non-goals (and why; these go in the README)

- **Multi-tenant programs:** tenancy is an access-control problem layered on top of the ledger, not part of its correctness.
- **Rules engine** (earn rates, tiers, promos): it decides *how many* points to post. The ledger only has to post them correctly. The caller sends the amount.
- **Gamification, UI, account-management endpoints, member auth.**

## Anti-goals (failure even if it "works")

- Floats anywhere near an amount.
- Any `UPDATE` or `DELETE` on ledger rows.
- An overspend check that lives only in Ruby.
- A flaky concurrency test.
- A squash-merged PR. That erases the TDD history, so merge with a merge commit (or a rebase merge).

## Constraints (existing repo)

- Rails 8.1 API-only, PostgreSQL 17, Ruby 3.3.12, `rspec-rails` and `rack-attack` already in the Gemfile. No `spec/` directory and no schema yet.
- `rack-attack` is currently in the `development, test` group. **Move it to the main group** so rate limiting runs in production.
- `.github/workflows/ci.yml` has Brakeman and RuboCop jobs. **Add a `test` job** with a `postgres:17` service that runs `bin/rails db:prepare && bundle exec rspec`.
- Use FactoryBot for test data (Owen's convention). Add `factory_bot_rails` to the test group.
- CI test job needs `DATABASE_URL` and `LEDGER_API_KEY` env vars, and `postgresql-client-17`: `pg_dump` 17 writes `\restrict` lines into `structure.sql` that the runner's older `psql` rejects (or confirm Rails 8.1 strips them).

## Approaches considered

1. **Lock the account row, with CHECK constraints guarding cached numbers. (Chosen.)** `SELECT … FOR UPDATE` on the account serialises writes per account. The cached `accounts.balance` and `batches.remaining` carry CHECK constraints, so even buggy Ruby cannot overdraw. Reconcile proves the caches equal the ledger.
2. **Derive everything from sums under an advisory lock.** Rejected: Postgres can't put a CHECK on a sum, so the "enforced by the DB" claim weakens to "a lock plus Ruby arithmetic", and reconcile has nothing to tie out.
3. **SERIALIZABLE isolation with retries.** Rejected: it needs retry loops, the thread test fails nondeterministically until they're right, and it's hard to defend live in a weekend project.

## Decisions made with Owen

- **Refunds of spent points (option A):** a reversal can only take back points that are still unspent in *that earn's own batch*. If there aren't enough, it gets a 422. The balance can never go negative.
- **Cashback (option A):** the unit is a property of the account: `unit ∈ {points, usd_cents}`. A member with points and cashback has two accounts. Every rule, lock and reconcile check is unit-agnostic.
- **Concurrency/enforcement:** approach 1 above.

## Data model

All amounts are `bigint`. Everything has explicit FKs and indexes on the FKs.

**accounts**
- `id`, `member_ref` (string, NOT NULL, the caller's member id), `unit` (string, CHECK in `points`/`usd_cents`), `balance bigint NOT NULL DEFAULT 0 CHECK (balance >= 0)`, timestamps. UNIQUE `(member_ref, unit)`, so one member has at most one points account and one cashback account.
- No create endpoint (the brief fixes four). `db/seeds.rb` creates two demo accounts (one points, one usd_cents) for the README curl example; specs use factories.
- `balance` is a cache of `SUM(ledger_entries.amount)`.

**ledger_entries** (append-only)
- `id`, `account_id` FK, `entry_type` (CHECK in `earn`/`redeem`/`expire`/`reverse`), `amount bigint NOT NULL` (signed), `idempotency_key` (string, NOT NULL, UNIQUE), `reference_id` (string, the caller's order/transaction id, nullable), `reversed_entry_id` FK → ledger_entries (only for `reverse`), `created_at`.
- CHECK on the sign: `earn` > 0; `redeem`, `expire` and `reverse` < 0. CHECK that `reversed_entry_id` is present iff `entry_type = 'reverse'`.
- The brief names the field `points`. It's called `amount` here because a cashback account's unit is cents. The README notes the rename in one line.

**batches** (one per earn entry)
- `id`, `account_id` FK, `earn_entry_id` FK UNIQUE, `original bigint CHECK (original > 0)`, `remaining bigint CHECK (remaining >= 0 AND remaining <= original)`, `expires_at timestamptz NOT NULL`, `created_at`.
- Index on `(account_id, expires_at, id)` for FIFO among unexpired batches with `remaining > 0`.

**batch_allocations** (append-only): which batch each debit drew from
- `id`, `ledger_entry_id` FK (a redeem, expire or reverse entry), `batch_id` FK, `amount bigint CHECK (amount > 0)`, `created_at`.

**Append-only enforcement:** a PL/pgSQL trigger `BEFORE UPDATE OR DELETE` on `ledger_entries` and `batch_allocations` that raises. A second trigger on `accounts` and `batches` raises on DELETE and on any UPDATE that changes a column other than `balance`/`remaining`/`updated_at` (so `unit`, `expires_at`, `account_id`, `original` are frozen). It goes in a reversible migration (`down` drops the trigger). `TRUNCATE` is not blocked, so test cleanup still works.

**Schema format:** switch to `config.active_record.schema_format = :sql` (`structure.sql`) so the triggers survive `db:prepare` in CI.

## Write path

The same shape for every write, in one transaction:

1. Validate params (see Security). If invalid → 422.
2. `Account.lock.find(id)` (`SELECT … FOR UPDATE`). Unknown account → 404.
3. **Idempotency (after the lock,** so same-account retries queue and see the committed row): if an entry with this `idempotency_key` exists, return its original representation with **200** (a fresh write returns 201). If it differs from the request in account, type, amount (for reverse: the resolved default amount) or `reversed_entry_id` → **409**.
4. Do the operation, append entries and allocations, update `accounts.balance` and `batches.remaining`. Business rejections (422) **raise** so the whole transaction rolls back, including any expiry written in step 4.

The only remaining race is the same key sent to two *different* accounts. It ends at the UNIQUE index. Rescue `ActiveRecord::RecordNotUnique` **outside** the `transaction` block (inside it, Postgres has aborted the transaction and the re-read fails), then re-read and return 200 or 409. Never rescue `CheckViolation` into a business error: it means a bug, and it surfaces as a 500.

**Earn:** `POST /accounts/:id/earn` with `{amount, idempotency_key, reference_id?, expires_at?}`. It inserts a `earn` entry plus a batch. `expires_at` defaults to 12 months from now and must be in the future.

**Redeem:** `POST /accounts/:id/redeem` with `{amount, idempotency_key, reference_id?}`. Under the lock it first **expires the account's due batches** (the same service the job uses), so expired points can never be spent and the balance is accurate. It then allocates FIFO by `expires_at, id` across batches with `remaining > 0`. If the total available is less than the amount → 422, `insufficient_balance`, and nothing is written. Otherwise it inserts one `redeem` entry (−amount) plus one allocation per batch touched.

**Reverse:** `POST /entries/:id/reverse` with `{amount?, idempotency_key, reference_id?}`. Only `earn` entries can be reversed; anything else → 422. `amount` defaults to the earn's full amount. It locks the earn's account and, like redeem, **expires the account's due batches first**, so the result never depends on when the sweep last ran. *Builder-check call.* The allowed amount is that batch's `remaining` (this already implies "never more than the original minus earlier reversals", since every reversal draws down the same batch). Over that limit → 422, `exceeds_reversible`. Otherwise it inserts a `reverse` entry (−amount, `reversed_entry_id` set) plus one allocation against that batch. Several partial reversals are allowed, each with its own key. "Exactly once" means the total reversed never exceeds the original, and a retried key never posts twice.

**Balance:** `GET /accounts/:id/balance` → `{account_id, unit, balance}`. It reads only and never writes. Points that have passed their date but haven't been swept yet still show until the job or the account's next redeem runs. This is documented in the README.

**Expire:** `Ledger::Expire.call(account)` (under the lock) finds batches with `expires_at <= ?` (bound to Ruby `Time.current`, never SQL `now()`, so `travel_to` works) and `remaining > 0`. For each one it writes an `expire` entry (−remaining), an allocation, and sets `remaining` to 0. The idempotency key is `expire:batch:<id>`, so a rerun is a no-op. `ExpireBatchesJob` (ActiveJob; the brief names an expire job, and it's a few lines) iterates accounts with due batches and calls it, **one transaction per account** (never one around the loop). `rake ledger:expire` runs the job inline. There's no scheduler: a cron or job runner would call the rake task.

Services live in `app/services/ledger/` (`Earn`, `Redeem`, `Reverse`, `Expire`, `Reconcile`). Controllers stay thin.

## Reconcile

`rake ledger:reconcile` → `Ledger::Reconcile.call` returns a list of discrepancies, prints them, and exits 1 if there are any (0 and "ledger reconciled: N accounts, M batches" when clean). It checks:

It runs inside one read-only `REPEATABLE READ` transaction, so a write that commits mid-run can't cause a false mismatch.

1. For each account, `balance = SUM(entries.amount)`.
2. For each account, `balance = SUM(batches.remaining)`.
3. For each batch, `remaining = original − SUM(allocations.amount)` (never over-consumed; the range itself is guaranteed by the CHECK).
4. For each debit entry (redeem, expire, reverse), `−amount = SUM(its allocations.amount)`.
5. Every allocation's batch belongs to its entry's account, and a reverse's allocations hit only the batch of its `reversed_entry_id`.
6. Every earn has exactly one batch, and its `original` equals the earn amount.

Specs prove each check *fails* on tampering: the cached columns via `update_columns`, and the append-only tables by `ALTER TABLE … DISABLE TRIGGER` inside the spec.

## Security (each maps to OWASP Top 10 2021)

- **A01 Broken Access Control / A07 Identification and Authentication Failures:** every request needs `Authorization: Bearer <LEDGER_API_KEY>`, compared with `ActiveSupport::SecurityUtils.secure_compare`. A missing or wrong key → 401. *This is my call:* the brief says "secrets from ENV", and an unauthenticated ledger would be the first thing a reviewer flags.
- **A03 Injection / input validation:** `params.permit` allowlist per action. `amount` must be a positive integer within bigint range (string or float input → 422). `idempotency_key` is 1–255 characters and must not start with `expire:` (that prefix is reserved for the expire job, so a caller can't take a batch's key and block its expiry). `reference_id` is at most 255 characters. `expires_at` must be ISO8601 and in the future. Everything goes through AR bind params.
- **A04 Insecure Design:** DB constraints, locks and append-only triggers (above).
- **A05 Security Misconfiguration / A02:** secrets only from `ENV` (`LEDGER_API_KEY`, `DATABASE_URL`). Read with `ENV.fetch` by key name. Nothing is hardcoded.
- **Rate limiting:** `Rack::Attack` throttles each IP to 60 requests a minute (writes) and 300 a minute (all), and over the limit returns 429. Rack::Attack gets its own `ActiveSupport::Cache::MemoryStore` (test env's `Rails.cache` is `:null_store`, which never counts; noted as single-process in the README). The spec calls `Rack::Attack.reset!` around examples. `LEDGER_API_KEY` is read with `ENV.fetch` at request time, not boot, so Brakeman and eager load don't need it.

## Error shape

`{ "error": "<code>", "message": "<human text>" }` with these codes: `invalid_params` (422), `insufficient_balance` (422), `exceeds_reversible` (422), `not_reversible` (422), `idempotency_conflict` (409), `not_found` (404), `unauthorized` (401), `rate_limited` (429).

## Tests (written first, in this order of rules)

Request specs for the API contract, service specs for the rules:

1. A repeated idempotency key returns the original result. The balance is credited once, and a mismatched replay returns 409.
2. A redeem over the balance is rejected. A DB-level spec proves the CHECK on `accounts.balance` and `batches.remaining` rejects a direct overdraw (`update_columns` raises `ActiveRecord::CheckViolation`, wrapped in `transaction(requires_new: true)` so the test transaction survives; same for trigger specs).
3. **Concurrency:** balance 100, two threads each redeem 80 with different keys. Assert exactly one 201 and exactly one 422 `insufficient_balance` (not a 500 from the CHECK, which is what you'd get without the lock), the balance is 20, and reconcile is clean. This needs `use_transactional_fixtures = false` for that example group, with one `TRUNCATE accounts, ledger_entries, batches, batch_allocations RESTART IDENTITY` around it (one statement, because of the FKs), and each thread on its own connection (`ActiveRecord::Base.connection_pool.with_connection`). Each thread waits on a shared `Queue`/latch so they start together.
4. A full reversal, a partial reversal, and several partials that add up to the original succeed. One more is rejected. A reversal after the points are spent is rejected (option A). Replaying a reversal key doesn't double-reverse.
5. Expired batches are skipped by redeem. The expire job writes offsetting entries and is idempotent when rerun. Uses `travel_to`.
6. A cashback account (`usd_cents`) behaves identically. A float amount (`"10.5"`) → 422.
7. The append-only triggers reject `update`/`destroy` on entries and allocations, and changes to frozen columns on accounts and batches.
8. Reconcile is clean after a mixed scenario and flags each kind of tampering.
9. Auth (401), param allowlist (unknown params ignored, bad types 422), rate limit (429).

**Commit discipline:** for each rule, commit `red: <rule>` (a failing spec), then `green: <rule>`, then `refactor: <what>` where useful. Run `rubocop -a` before the final commit.

## README (under one page)

Setup and running specs, the four endpoints with a curl example, and:

- **Why a points balance is a liability:** an unredeemed balance is a promise the business owes the member, settled later in goods, discounts or cash. So it sits on the books as an obligation, not as revenue earned. Expiry and redemption are how that obligation is settled or released, and the ledger is the record supporting the number. (Keep it to this level, with no citations of specific standards' paragraphs.)
- **Why append-only:** an auditor needs every balance to trace back to the source transactions that produced it. Correcting an error by editing a row destroys that trail. Correcting it with an offsetting entry keeps both the error and its fix visible. The reconcile task is the tie-out: the cached balances agree with the detail.
- What was deliberately not built, and why (Non-goals above).

## Left to the builder

- Exact JSON field naming beyond what's above, file layout inside `spec/`, and the factory names.
- Whether `ExpireBatchesJob` batches its account query (fine either way at this scale).
- Choosing between `database_cleaner-active_record` and a hand-rolled `TRUNCATE` for the concurrency group (prefer the hand-rolled version: fewer dependencies).
