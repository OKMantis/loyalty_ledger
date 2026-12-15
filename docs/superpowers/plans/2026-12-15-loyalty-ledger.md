# loyalty-ledger Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Rails API-only points/cashback ledger with four endpoints whose integrity rules are enforced in Postgres, proven by test-first specs, and tied out by `rake ledger:reconcile`.

**Architecture:** Append-only `ledger_entries` + `batch_allocations`; cached `accounts.balance` and `batches.remaining` guarded by CHECK constraints and mutated only under `SELECT … FOR UPDATE` on the account row. Thin controllers call `Ledger::*` service objects; a reconcile service proves the caches equal the ledger.

**Tech Stack:** Ruby 3.3.12, Rails 8.1 (API-only), PostgreSQL 17, RSpec + FactoryBot, Rack::Attack, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-08-loyalty-ledger-design.md` (read it alongside this plan; this plan does not repeat its rationale).

## Global Constraints

- All amounts are `bigint`; never `Float`/`BigDecimal` anywhere in amount paths. API accepts `amount` only as a JSON integer, `1..9_223_372_036_854_775_807`.
- No `UPDATE`/`DELETE` on `ledger_entries` or `batch_allocations`, ever, in app code.
- Commit discipline per rule: `red: <rule>` (failing spec committed), then `green: <rule>`, then optional `refactor: <what>`. Commit messages imperative, ≤72-char subject, ending with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Work on `feature/loyalty-ledger`. Never squash-merge the PR.
- Schema changes go through the **migrator** agent (Owen's rule); migrations must be reversible.
- Secrets: `ENV.fetch("LEDGER_API_KEY")` read at request time; in specs set/restore only that key. Never dump `ENV`.
- Error body is always `{ "error": "<code>", "message": "<text>" }`.
- Time comparisons for expiry bind Ruby `Time.current`; never SQL `now()`.
- Run `bin/rubocop -a` before the final commit.

## Review Focus

1. Malformed JSON body (`{"amount":`) → 422 `invalid_params`, not 500. *(Task 2)*
2. `amount` of `2**63` or `0` or `-5` → 422 `invalid_params`, not a PG out-of-range 500. *(Task 2)*
3. `LEDGER_API_KEY` set to `""` must not let a bare `Authorization: Bearer ` through → 401. *(Task 2)*
4. Reverse of a missing entry id → 404; of a `redeem`/`reverse` entry → 422 `not_reversible`. *(Task 5)*
5. Same idempotency key reused across *different operations* (earn key replayed on redeem) → 409, never a second posting. *(Task 3)*

---

## File Structure

```
Gemfile                                   rack-attack → main group; factory_bot_rails → test
config/application.rb                     schema_format = :sql
config/initializers/rack_attack.rb        throttles + 429 responder
config/routes.rb                          4 routes
.github/workflows/ci.yml                  + test job
db/migrate/*                              4 tables, CHECKs, 2 trigger functions
db/structure.sql                          generated
db/seeds.rb                               2 demo accounts
app/models/{account,ledger_entry,batch,batch_allocation}.rb
app/services/ledger/errors.rb             Ledger::Error + subclasses
app/services/ledger/result.rb             Ledger::Result
app/services/ledger/write.rb              lock + idempotency wrapper (shared by all writes)
app/services/ledger/{earn,redeem,reverse,expire,reconcile}.rb
app/jobs/expire_batches_job.rb
app/controllers/application_controller.rb auth + rescue_from + param helpers
app/controllers/{accounts,entries}_controller.rb
lib/tasks/ledger.rake                     ledger:reconcile, ledger:expire
spec/rails_helper.rb, spec/support/*.rb, spec/factories/*.rb
spec/db/*_spec.rb, spec/services/ledger/*_spec.rb, spec/requests/*_spec.rb
README.md
```

## Shared Interfaces (defined in Tasks 1–2, used everywhere)

```ruby
# app/services/ledger/errors.rb
module Ledger
  class Error < StandardError            # #code -> Symbol, #status -> Integer
  class InvalidParams      < Error       # :invalid_params, 422
  class InsufficientBalance < Error      # :insufficient_balance, 422
  class ExceedsReversible  < Error       # :exceeds_reversible, 422
  class NotReversible      < Error       # :not_reversible, 422
  class IdempotencyConflict < Error      # :idempotency_conflict, 409
end

# app/services/ledger/result.rb
Ledger::Result = Data.define(:entry, :created)   # created: true → 201, false (replay) → 200

# app/services/ledger/write.rb
Ledger::Write.call(account_id:, idempotency_key:, expect:) { |locked_account| -> LedgerEntry } -> Ledger::Result
#   expect: { entry_type:, amount:, reversed_entry_id: } — compared to an existing entry with the same key
#   (plus account_id); mismatch raises IdempotencyConflict.

LedgerEntry#as_api_json -> Hash  # {id, account_id, entry_type, amount, idempotency_key, reference_id, reversed_entry_id, created_at}
```

Services (each returns `Ledger::Result`, raises `Ledger::Error`):
- `Ledger::Earn.call(account_id:, amount:, idempotency_key:, reference_id: nil, expires_at: nil)`
- `Ledger::Redeem.call(account_id:, amount:, idempotency_key:, reference_id: nil)`
- `Ledger::Reverse.call(entry_id:, idempotency_key:, amount: nil, reference_id: nil)`
- `Ledger::Expire.call(account) -> Array<LedgerEntry>` (caller must hold the account lock)
- `Ledger::Reconcile.call -> Array<String>` (empty = clean)

---

### Task 1: Test harness, CI, schema and DB guards (rules 2-DB and 7)

**Files:**
- Modify: `Gemfile`, `config/application.rb`, `.github/workflows/ci.yml`
- Create: `.rspec`, `spec/rails_helper.rb`, `spec/spec_helper.rb`, `spec/factories/*.rb`, `db/migrate/*`, `db/structure.sql`, `app/models/{account,ledger_entry,batch,batch_allocation}.rb`
- Test: `spec/db/constraints_spec.rb`, `spec/db/append_only_spec.rb`

**Interfaces:**
- Produces: tables/columns exactly as spec §Data model; models `Account` (`has_many :ledger_entries, :batches`), `LedgerEntry` (`belongs_to :account`, `has_one :batch, foreign_key: :earn_entry_id`, `has_many :batch_allocations`, `belongs_to :reversed_entry, optional`), `Batch` (`belongs_to :account, :earn_entry`), `BatchAllocation` (`belongs_to :ledger_entry, :batch`). Factories `:account` (`member_ref` sequence, `unit "points"`), trait `:cashback` (`unit "usd_cents"`).
- Produces: `spec/support/db_helpers.rb` → `expect_db_rejection(error_class) { ... }` that runs the block in `ActiveRecord::Base.transaction(requires_new: true)` and expects `error_class`.

- [ ] **Step 1: Harness chore commit.** Move `rack-attack` to the main group; add `factory_bot_rails` to `:test`; `bundle install`; `bin/rails generate rspec:install`; `config.include FactoryBot::Syntax::Methods`; load `spec/support/**`; set `ENV["LEDGER_API_KEY"] ||= "test-key"` in `rails_helper.rb`; set `config.active_record.schema_format = :sql`. Add CI job `test`: `services.postgres: image postgres:17` with `POSTGRES_PASSWORD: postgres`, health-check `pg_isready`; env `RAILS_ENV=test`, `DATABASE_URL=postgres://postgres:postgres@localhost:5432/loyalty_ledger_test`, `LEDGER_API_KEY=ci-test-key`; step `sudo apt-get install -y postgresql-client-17` (via the PGDG apt repo) before `bin/rails db:prepare && bundle exec rspec`. Run `bundle exec rspec` → "0 examples, 0 failures". Commit `chore: add RSpec, FactoryBot, structure.sql and CI test job`.

- [ ] **Step 2: Write failing DB specs.**

`spec/db/constraints_spec.rb` (each via `expect_db_rejection(ActiveRecord::CheckViolation)`):
- `accounts.balance` set to `-1` with `update_columns`.
- `accounts.unit = "eur"` on insert.
- `batches.remaining` set to `-1`, and to `original + 1`.
- `ledger_entries` insert `entry_type: "earn", amount: -5`; `entry_type: "redeem", amount: 5`; `entry_type: "reverse"` with `reversed_entry_id: nil`; `entry_type: "earn"` with a `reversed_entry_id`.
- duplicate `idempotency_key` → `ActiveRecord::RecordNotUnique`; duplicate `(member_ref, unit)` → `RecordNotUnique`.

`spec/db/append_only_spec.rb` (use `update_all`/`delete_all` so the DB, not Ruby, is tested; expect `ActiveRecord::StatementInvalid` with message matching `/append-only/`):
- `LedgerEntry.where(id:).update_all(amount: 1)` and `.delete_all` raise.
- Same for `BatchAllocation`.
- `Account.where(id:).update_all(unit: "usd_cents")` raises; `update_all(balance: 5)` succeeds; `delete_all` raises.
- `Batch` `update_all(expires_at: 1.year.from_now)` / `original:` / `account_id:` raise; `update_all(remaining: 0)` succeeds; `delete_all` raises.

- [ ] **Step 3: Run** `bundle exec rspec spec/db` → FAIL (tables don't exist). Commit `red: database guards for balances, signs, append-only rows`.

- [ ] **Step 4: Migrations (via migrator agent).** Four create-table migrations matching spec §Data model (FK constraints + FK indexes; `index (account_id, expires_at, id)` on batches; unique `earn_entry_id`). One reversible migration with `up`/`down` creating/dropping:
  - `ledger_append_only()` raising `'% is append-only', TG_TABLE_NAME` → `BEFORE UPDATE OR DELETE` on `ledger_entries`, `batch_allocations`.
  - `ledger_frozen_columns()` → on `accounts`/`batches`: raise on DELETE; on UPDATE raise if `to_jsonb(NEW) - '{balance,remaining,updated_at}'::text[] IS DISTINCT FROM to_jsonb(OLD) - '{balance,remaining,updated_at}'::text[]`. Message must contain `append-only` (e.g. `'% rows are append-only except cached totals'`).
  Then add the models with associations. `bin/rails db:migrate` regenerates `db/structure.sql`.

- [ ] **Step 5: Run** `bundle exec rspec spec/db` → PASS. Commit `green: database guards for balances, signs, append-only rows`.

---

### Task 2: API skeleton, `Ledger::Write`, earn and balance (rule 1 for earn; auth; validation)

**Files:**
- Create: `app/services/ledger/{errors,result,write,earn}.rb`, `app/controllers/accounts_controller.rb`
- Modify: `app/controllers/application_controller.rb`, `config/routes.rb`, `app/models/ledger_entry.rb`
- Test: `spec/services/ledger/earn_spec.rb`, `spec/requests/earn_and_balance_spec.rb`, `spec/requests/auth_and_validation_spec.rb`, `spec/support/request_helpers.rb`

**Interfaces:**
- Produces: Shared Interfaces block above; routes `post "accounts/:id/earn"`, `post "accounts/:id/redeem"`, `post "entries/:id/reverse"`, `get "accounts/:id/balance"`; `spec/support/request_helpers.rb` → `auth_headers` (`{"Authorization" => "Bearer #{ENV.fetch("LEDGER_API_KEY")}"}`) and `json` (parsed body). Requests in specs use `as: :json`.
- Produces: `ApplicationController#require_amount!(value) -> Integer` (raises `InvalidParams` unless `Integer` within 1..bigint max), `#require_key!(value) -> String` (1–255 chars, not starting with `expire:`), `#optional_string!(value, max: 255)`, `#optional_time!(value) -> Time | nil` (ISO8601, must be > `Time.current`). Params read via `params.permit(...)` per action; unknown keys ignored.

- [ ] **Step 1: Write failing specs.**

`earn_spec.rb`:
- earn 100 → `Result.created == true`, entry `entry_type "earn"`, `amount 100`; `account.reload.balance == 100`; one `Batch` with `original 100, remaining 100, expires_at ≈ 12.months.from_now`.
- explicit `expires_at` is stored.
- same key + same body twice → second `created == false`, same `entry.id`, balance 100, `LedgerEntry.count == 1`.
- same key, `amount: 50` → raises `Ledger::IdempotencyConflict`; same key, different account → `IdempotencyConflict`.

`earn_and_balance_spec.rb`:
- POST earn → 201 with `json["amount"] == 100`; replay → 200 with identical body; GET balance → `{"account_id"=>id, "unit"=>"points", "balance"=>100}`.
- unknown account → 404 `{"error"=>"not_found"}`.

`auth_and_validation_spec.rb`:
- no header → 401 `unauthorized`; wrong token → 401.
- with `ENV["LEDGER_API_KEY"] = ""` (restore after), `Authorization: Bearer ` → 401. *(Review Focus 3)*
- `amount` values `"100"`, `10.5`, `"10.5"`, `0`, `-5`, `2**63`, missing → 422 `invalid_params`. *(Review Focus 2)*
- `idempotency_key` `""`, 256 chars, `"expire:batch:1"` → 422.
- `expires_at` `"yesterday"` and `1.day.ago.iso8601` → 422.
- raw body `'{"amount":'` with `CONTENT_TYPE: application/json` → 422 `invalid_params`. *(Review Focus 1)*
- extra param `balance: 999` is ignored (201, balance 100).

- [ ] **Step 2: Run** `bundle exec rspec spec/services spec/requests` → FAIL. Commit `red: earn, balance, idempotent replay, auth and input validation`.

- [ ] **Step 3: Implement.**
  - `Ledger::Write.call`: `ApplicationRecord.transaction { account = Account.lock.find(account_id); existing = LedgerEntry.find_by(idempotency_key:); return replay(existing) if existing; Result.new(yield(account), true) }`, with `rescue ActiveRecord::RecordNotUnique` **outside** the transaction that re-reads by key and returns `replay`. `replay` raises `IdempotencyConflict` if `existing.account_id != account_id` or any `expect` attribute differs; else `Result.new(existing, false)`.
  - `Ledger::Earn`: inside the Write block, create entry + batch (`expires_at || 12.months.from_now`), `account.update!(balance: account.balance + amount)`.
  - `ApplicationController`: `before_action :authenticate!` → 401 unless key present and `ActiveSupport::SecurityUtils.secure_compare(token, key)`; `rescue_from Ledger::Error`, `ActiveRecord::RecordNotFound` (404), `ActionDispatch::Http::Parameters::ParseError` (422 `invalid_params`).
  - `AccountsController#earn` (201/200 from `result.created`), `#balance`.

- [ ] **Step 4: Run** `bundle exec rspec` → PASS. Commit `green: earn, balance, idempotent replay, auth and input validation`.

---

### Task 3: Redeem with FIFO and DB-backed rejection (rule 2)

**Files:**
- Create: `app/services/ledger/redeem.rb`
- Modify: `app/controllers/accounts_controller.rb`
- Test: `spec/services/ledger/redeem_spec.rb`, `spec/requests/redeem_spec.rb`

**Interfaces:**
- Consumes: `Ledger::Write`, `Ledger::Earn`.
- Produces: `Ledger::Redeem.call(...)`; private `Ledger::Redeem#allocate!(account, entry, amount)` pattern (FIFO over `account.batches.where("remaining > 0 AND expires_at > ?", Time.current).order(:expires_at, :id)`) — Task 6 adds the expire-first call before it.

- [ ] **Step 1: Write failing specs.**
- earns A (50, expires in 1 month) then B (100, expires in 6 months); redeem 70 → A `remaining 0`, B `remaining 80`, two allocations (50 against A, 20 against B), entry `amount -70`, balance 80.
- redeem 81 when balance 80 → raises `InsufficientBalance`; `LedgerEntry.count`, `BatchAllocation.count` and every `remaining` unchanged.
- earn with key `k1` then redeem with key `k1` → `IdempotencyConflict`, balance unchanged. *(Review Focus 5)*
- request: redeem → 201; over-balance → 422 `insufficient_balance`; replay → 200 same body.

- [ ] **Step 2: Run** → FAIL. Commit `red: redeem FIFO and reject redeem over balance`.
- [ ] **Step 3: Implement** `Ledger::Redeem` (inside Write: sum available; `raise InsufficientBalance` if short; create entry; walk batches, `batch.update!(remaining: ...)` + `BatchAllocation.create!`; decrement balance) and the controller action.
- [ ] **Step 4: Run** `bundle exec rspec` → PASS. Commit `green: redeem FIFO and reject redeem over balance`.

---

### Task 4: Concurrency proof (rule 3)

**Files:**
- Test: `spec/services/ledger/concurrency_spec.rb`
- Modify (red only): `app/services/ledger/write.rb`

**Interfaces:**
- Consumes: `Ledger::Earn`, `Ledger::Redeem`, `Ledger::Reconcile` is not yet available — assert the tie-out inline here (sum of entries == balance == sum of remaining); Task 8 adds a `Reconcile.call == []` assertion.

- [ ] **Step 1: Write the spec.** `self.use_transactional_tests = false`; `before`/`after`: `ActiveRecord::Base.connection.execute("TRUNCATE accounts, ledger_entries, batches, batch_allocations RESTART IDENTITY")`. Repeat 10 times (10 fresh accounts, to make the race reliable): earn 100; two threads each wait on a shared `Queue` gate, then inside `ActiveRecord::Base.connection_pool.with_connection` call `Ledger::Redeem.call(amount: 80, idempotency_key: SecureRandom.uuid)` capturing the `Result` or exception. Assert per account: exactly one `Result`, exactly one `Ledger::InsufficientBalance` (any other exception class fails the test), balance 20, `SUM(entries.amount) == 20`, `SUM(batches.remaining) == 20`.
- [ ] **Step 2: Show it red.** Temporarily change `Account.lock.find` → `Account.find` in `Ledger::Write`; run the spec → FAIL (double spend or `CheckViolation`). Commit the spec plus the unlocked `write.rb` as `red: two concurrent redeems cannot spend the same points`.
- [ ] **Step 3: Restore** `Account.lock.find`. Run `bundle exec rspec` → PASS. Commit `green: lock account row so concurrent redeems serialise`.

---

### Task 5: Reverse (refund), full and partial, exactly once (rule 4)

**Files:**
- Create: `app/services/ledger/reverse.rb`, `app/controllers/entries_controller.rb`
- Test: `spec/services/ledger/reverse_spec.rb`, `spec/requests/reverse_spec.rb`

**Interfaces:**
- Consumes: `Ledger::Write` (account_id resolved from `LedgerEntry.find(entry_id)` before the lock — entries are immutable), `Ledger::Earn`, `Ledger::Redeem`.
- Produces: `Ledger::Reverse.call(...)`; `expect` passes `entry_type: "reverse", amount: -(amount || earn.amount), reversed_entry_id: earn.id`.

- [ ] **Step 1: Write failing specs.**
- earn 100; reverse with no amount → entry `amount -100`, `reversed_entry_id == earn.id`, batch `remaining 0`, balance 0, one allocation of 100 against that batch.
- earn 100; reverse 30 (k1), reverse 70 (k2) → balance 0; reverse 1 (k3) → `ExceedsReversible`.
- replay k1 → `created false`, balance unchanged; k1 with amount 31 → `IdempotencyConflict`.
- earn 100, redeem 80, reverse 100 → `ExceedsReversible`; reverse 20 → succeeds (option A).
- two earns; redeem drains earn A; reversing earn B by 50 only touches B's batch.
- reversing a `redeem` entry or a `reverse` entry → `NotReversible`; request for missing id → 404 `not_found`. *(Review Focus 4)*
- request: 201 then 200 on replay; 422 `exceeds_reversible`.
- [ ] **Step 2: Run** → FAIL. Commit `red: reverse earn exactly once, including partial refunds`.
- [ ] **Step 3: Implement** `Ledger::Reverse` (raise `NotReversible` unless earn; lock via Write; `raise ExceedsReversible if amount > earn.batch.reload.remaining`; entry + allocation + batch/balance updates) and `EntriesController#reverse`.
- [ ] **Step 4: Run** `bundle exec rspec` → PASS. Commit `green: reverse earn exactly once, including partial refunds`.

---

### Task 6: Expiry: service, job, rake, expire-first (rule 5)

**Files:**
- Create: `app/services/ledger/expire.rb`, `app/jobs/expire_batches_job.rb`, `lib/tasks/ledger.rake` (`ledger:expire` only for now)
- Modify: `app/services/ledger/redeem.rb`, `app/services/ledger/reverse.rb`
- Test: `spec/services/ledger/expire_spec.rb`, `spec/jobs/expire_batches_job_spec.rb`

**Interfaces:**
- Produces: `Ledger::Expire.call(account)`; `ExpireBatchesJob#perform` (no args): for each `Batch.where("remaining > 0 AND expires_at <= ?", Time.current).distinct.pluck(:account_id)`, `ApplicationRecord.transaction { Ledger::Expire.call(Account.lock.find(id)) }`.

- [ ] **Step 1: Write failing specs** (use `travel_to`):
- earn 100 expiring in 1 day + earn 50 expiring in 1 year; travel 2 days; redeem 120 → `InsufficientBalance`, **and** no expire entry persisted (rollback); redeem 50 → succeeds, and an `expire` entry `-100` with key `expire:batch:<id>` exists; balance 0.
- earn 100 expiring in 1 day; redeem 30; travel 2 days; reverse the earn by 10 → `ExceedsReversible` (batch expired first).
- job: two accounts with due batches → one `expire` entry each for the remaining amount, allocation present, `remaining 0`, balances reduced; running the job again creates nothing.
- `Rake::Task["ledger:expire"].invoke` performs the job (`Rails.application.load_tasks` once; `reenable` after).
- [ ] **Step 2: Run** → FAIL. Commit `red: expired points cannot be redeemed; expire job offsets them`.
- [ ] **Step 3: Implement** `Ledger::Expire`, call it first inside the Write block of Redeem and Reverse, the job, and the rake task (`ExpireBatchesJob.perform_now`).
- [ ] **Step 4: Run** `bundle exec rspec` → PASS. Commit `green: expired points cannot be redeemed; expire job offsets them`.

---

### Task 7: Cashback is the same ledger in cents (rule 6)

**Files:**
- Test: `spec/requests/cashback_spec.rb`

- [ ] **Step 1: Write the spec** for an `:account, :cashback`: earn 1999 → balance `{"unit"=>"usd_cents","balance"=>1999}` (an `Integer` in JSON); redeem 999 → 1000; reverse the earn by 1000 → 0; `amount: 19.99` and `"19.99"` → 422. Run it.
- [ ] **Step 2:** Expected PASS already (the design is unit-agnostic, validation from Task 2). Commit `test: cashback account behaves identically in integer cents`. If anything fails, commit it as `red:` and fix it with a `green:` commit.

---

### Task 8: Reconcile (audit tie-out)

**Files:**
- Create: `app/services/ledger/reconcile.rb`
- Modify: `lib/tasks/ledger.rake` (`ledger:reconcile`), `spec/services/ledger/concurrency_spec.rb` (add `expect(Ledger::Reconcile.call).to eq([])`)
- Test: `spec/services/ledger/reconcile_spec.rb`, `spec/tasks/ledger_reconcile_spec.rb`

**Interfaces:**
- Produces: `Ledger::Reconcile.call -> Array<String>`; each string names the check and ids, e.g. `"account 3: balance 20 != sum(entries) 40"`. If `ApplicationRecord.connection.transaction_open?` (transactional specs) it runs the checks directly; otherwise it wraps them in `transaction(isolation: :repeatable_read)` + `SET TRANSACTION READ ONLY`. Rake task: prints each discrepancy, `exit 1` if any; else prints `"ledger reconciled: N accounts, M batches"`.

- [ ] **Step 1: Write failing specs.** A mixed scenario (2 accounts, earns, FIFO redeem, partial reverse, expire via `travel_to`) → `Reconcile.call == []`. Then one example per check (spec §Reconcile 1–6), each tampering once and expecting a message matching its check:
  1. `account.update_columns(balance: +10)` → also trips check 2 (assert both appear).
  2. `batch.update_columns(remaining: remaining - 1)` → checks 2 and 3.
  3. covered by 2.
  4–6. Inside the example: `ActiveRecord::Base.connection.execute("ALTER TABLE batch_allocations DISABLE TRIGGER USER")` (and `ledger_entries` as needed), then: change an allocation's `amount` (check 4); repoint an allocation's `batch_id` to another account's batch (check 5); delete the batch of a fresh earn that has no allocations, so the FK allows it (disable `batches` triggers) (check 6). The test transaction rolls the ALTER back.
  - Rake: clean DB → exit 0 and prints `ledger reconciled`; tampered → `SystemExit` with status 1.
- [ ] **Step 2: Run** → FAIL. Commit `red: reconcile ties cached balances and batches to the ledger`.
- [ ] **Step 3: Implement** each check as one SQL aggregate query (`GROUP BY … HAVING` mismatch), plus the rake task.
- [ ] **Step 4: Run** `bundle exec rspec` → PASS. Commit `green: reconcile ties cached balances and batches to the ledger`.

---

### Task 9: Rate limiting (security)

**Files:**
- Create: `config/initializers/rack_attack.rb`
- Modify: `spec/rails_helper.rb` (`config.before { Rack::Attack.reset! }`)
- Test: `spec/requests/rate_limit_spec.rb`

**Interfaces:**
- Produces: `Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new`; throttle `"writes/ip"` limit 60 / 60s when `req.post?`; throttle `"req/ip"` limit 300 / 60s; `throttled_responder` → `[429, {"content-type"=>"application/json"}, [{error: "rate_limited", message: "Too many requests"}.to_json]]`.

- [ ] **Step 1: Write the failing spec:** 60 earns with distinct keys → all 201; the 61st → 429 `rate_limited`; a GET balance still succeeds (under 300).
- [ ] **Step 2: Run** → FAIL. Commit `red: rate limit writes per IP`.
- [ ] **Step 3: Implement** the initializer.
- [ ] **Step 4: Run** `bundle exec rspec` → PASS. Commit `green: rate limit writes per IP`.

---

### Task 10: Seeds, README, lint, CI green

**Files:**
- Create/Modify: `db/seeds.rb`, `README.md`

- [ ] **Step 1:** `db/seeds.rb`: `Account.find_or_create_by!(member_ref: "demo-member", unit: "points")` and the same for `"usd_cents"`; print their ids. Run `bin/rails db:seed` twice → no error, 2 accounts.
- [ ] **Step 2:** Write `README.md`, **under one page** (~60 lines): setup (`bin/setup`, `LEDGER_API_KEY`), `bundle exec rspec`, the four endpoints with one curl example, `rake ledger:expire` / `rake ledger:reconcile`; the `points` → `amount` rename in one line; the balance-shows-unswept-expired-points note; the single-process Rack::Attack store note; the liability and append-only sections worded as spec §README; "Not built" (multi-tenant programs, rules engine, gamification) with the one-line reasons from spec §Non-goals; a note that the PR must not be squash-merged.
- [ ] **Step 3:** `bin/rubocop -a`; `bundle exec rspec` → all green; `bin/rails db:seed && bin/rails ledger:reconcile` → `ledger reconciled: 2 accounts, 0 batches`, exit 0. Commit `refactor: lint` (if rubocop changed anything) and `docs: README with audit rationale and non-goals`.
- [ ] **Step 4:** Push the branch and open the PR (merge-commit, not squash). Confirm the `test`, `lint` and `scan_ruby` CI jobs are green; fix any failures with a `fix:` commit.
