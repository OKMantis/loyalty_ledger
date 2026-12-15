# loyalty-ledger

A points and cashback ledger as a Rails 8.1 API. Rules are enforced in Postgres (CHECK constraints, row locks, append-only triggers) and tied out by an audit task.

## Setup

Requires Ruby 3.3.14 and PostgreSQL 17 (`db/structure.sql` is dumped by `pg_dump` 17).

    bin/setup --skip-server
    export LEDGER_API_KEY=some-long-random-string
    bin/rails db:seed          # two demo accounts: points and usd_cents
    bundle exec rspec
    bin/rails server

## API

All requests need `Authorization: Bearer $LEDGER_API_KEY`.

- `POST /accounts/:id/earn` with `amount`, `idempotency_key`, optional `reference_id`, `expires_at` (defaults to 12 months after the earn)
- `POST /accounts/:id/redeem` with `amount`, `idempotency_key`, optional `reference_id`
- `POST /entries/:id/reverse` with `idempotency_key`, optional `amount`, `reference_id`
- `GET /accounts/:id/balance`

    curl -X POST localhost:3000/accounts/1/earn \
      -H "Authorization: Bearer $LEDGER_API_KEY" -H "Content-Type: application/json" \
      -d '{"amount": 500, "idempotency_key": "order-1001"}'

Limits (422 `invalid_params` otherwise): `amount` is an integer from 1 to 10^12; `idempotency_key` is 1-255 characters and must not start with `expire:`; `reference_id` is at most 255 characters; `expires_at` is ISO8601, in the future and at most 100 years out. An earn that would push the balance past the bigint maximum is also rejected.

`amount` is a JSON integer. It is called `amount` rather than `points` because cashback accounts count cents. Errors are `{"error", "message"}`. A new write returns 201, a replayed idempotency key returns 200 with the original body, and a replay that differs from the original returns 409. Redeem spends the soonest-expiring points first.

`GET balance` only reads. Points past their expiry date still show until `rake ledger:expire` or the account's next redeem or reverse sweeps them. `rake ledger:reconcile` checks that entry sums = balances = batch remainders, allocations = debits, allocations stay on the right account and batch, and each earn has one batch. It exits 1 on any mismatch.

Rate limiting (Rack::Attack, 60 writes and 300 requests per minute per IP) uses a per-process memory store. Counters are per Puma worker, so the effective limit multiplies by `WEB_CONCURRENCY`. A shared store such as Redis is the upgrade path.

## Why a points balance is a liability

An unredeemed balance is a promise the business owes the member, settled later in goods, discounts or cash. It sits on the books as an obligation, not as revenue earned. Expiry and redemption settle or release that obligation, and the ledger is the record supporting the number.

## Why the ledger is append-only

An auditor needs every balance to trace back to the transactions that produced it. Editing a row to correct an error destroys that trail. An offsetting entry keeps both the error and its fix visible. Database triggers reject UPDATE and DELETE on ledger entries and allocations. The only mutable fields are the cached `accounts.balance` and `batches.remaining` (plus timestamps), and `ledger:reconcile` is the tie-out that proves they agree with the detail.

## Not built

- Multi-tenant programs: tenancy is access control layered on top of the ledger, not part of its correctness.
- Rules engine (earn rates, tiers, promos): it decides how many points to post. The ledger only has to post them correctly, so the caller sends the amount.
- Gamification, UI, account-management endpoints, member auth.

## Merging

Merge the PR with a merge commit or rebase, not a squash. The `red:` / `green:` history shows the tests came first.
