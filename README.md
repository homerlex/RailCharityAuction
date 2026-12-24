# Rail Charity Auction

An eBay-style charity auction site. Admins run the listings, people sign up and bid, winners pay
through a (stubbed) payment gateway and give a shipping address, and admins handle fulfilment from a
back office driven by an asynchronous (stubbed) shipping processor. There is also a read-only admin
JSON API.

The design and its reasoning live in [plans/initial_offering/plan.md](plans/initial_offering/plan.md).
This README documents only what exists.

## Features

All nine phases of the initial plan are built:

- [x] **Foundation** (phase 1): sign up / sign in / password reset, bidder and admin roles, forced password change
  (applies to every page), password change signs out other sessions, rate limits, `bin/create_admin`,
  SimpleCov, system tests in CI
- [x] **Catalog** (phase 2): categories, admin listing CRUD with photos and editing rules, public listings
  index (Active/Closed tabs, category filter, safe keyword search, sorting, 24 per page) and item page,
  `bin/seed_demo`
- [x] **Bidding** (phase 3): locked bid placement, live price/history updates over Turbo Streams, per-viewer
  "high bidder / outbid" banner, server-anchored countdown, outbid email, optional soft close
- [x] **Closing** (phase 4): close job plus every-minute safety sweep, sold/unsold with hidden reserve, orders,
  won/not-won emails, My Activity page
- [x] **Payments** (phase 5): stub gateway with magic test cards, checkout with shipping address,
  idempotent three-step charge, reconcile job and sweep for timeouts, receipt and failure emails
- [x] **Shipping** (phase 6): shipments, stub processor with simulation scenarios, label job with full attempt
  log and retries, manual retry with key rotation, stuck-shipment sweeper, tracking email
- [x] **Back office** (phase 7): dashboard, orders (cancel, settle by hand, mark refunded), shipments, users,
  API tokens, Mission Control – Jobs
- [x] **Admin API** (phase 8): read-only REST and GraphQL APIs with bearer tokens and field allowlists ([docs/api.md](docs/api.md))
- [x] **Hardening** (phase 9): system tests for the main flows, coverage gate, Brakeman clean

## Requirements and setup

- Ruby 3.4 (see `.ruby-version`)
- PostgreSQL. Connection settings come from env vars, usually set in a `.env` file (gitignored):
  `POSTGRES_HOST` (default `localhost`), `POSTGRES_PORT` (5432), `POSTGRES_USER` (`postgres`), `POSTGRES_PASSWORD`.
  Development uses three databases (app, Solid Queue, Solid Cable); the test env uses two (app, Solid Queue).
- libvips is optional: photos are shown at their original size, without variants.
- Google Chrome for system tests (Selenium Manager downloads one if none is installed).

```bash
bin/setup           # installs gems, prepares the databases (and seeds demo data in development), starts bin/dev
bin/setup --skip-server
bin/dev             # web server + Solid Queue jobs process (Procfile.dev, uses foreman)
```

Background jobs (closing auctions, emails, payments, shipping labels) only run while the jobs process
is running, so use `bin/dev` rather than `bin/rails server` alone.

## Admin user

```bash
bin/create_admin --name "Jane Doe" --email jane@example.org
# or
bin/rails "admin:create[Jane Doe,jane@example.org]"
# automation: read the password from stdin (not shell history); no forced change
echo "$ADMIN_PASSWORD" | bin/create_admin --name "Jane Doe" --email jane@example.org --password-from-stdin
```

- A new admin gets a random password, printed **once**. They must change it at first sign-in: until they
  do, every page redirects to the change-password page.
- If the email already exists, that user is promoted to admin (no duplicate is created).
- Missing or invalid arguments print usage and exit non-zero.
- The admin role can never be set through sign-up or any bidder-facing form. Admins can promote and
  demote other users in the back office (not themselves, and never the last admin; role changes run one at a
  time, so two admins can't demote each other at the same moment).

## Demo data

```bash
bin/seed_demo                                  # 200 items, 50 bidders (added to what's there)
bin/seed_demo --items 500 --users 120          # bigger data set (minimum 50 items)
bin/seed_demo --reset                          # wipe auction data first (asks to confirm; --yes skips)
bin/seed_demo --seed 42                        # same data on every run (default seed 1234)
bin/seed_demo --no-images                      # skip placeholder photos (faster)
bin/rails "demo:seed[200,50]"                  # same as bin/seed_demo --items 200 --users 50
bin/rails db:seed                              # development only: bin/seed_demo with defaults
```

- **Logins** (password `password` for all): `admin@demo.test`, and `bidder1@demo.test` … `bidderN@demo.test`.
  Bidders 1–3 are "power bidders" who bid on many items.
- About 10 categories of uneven size: one with 3+ pages of active items, **Home & Garden with exactly 24
  active items** (one full page), **Vintage Toys** with a single item and **Services** empty.
- About 70% active listings (2–3 end about 2 minutes after seeding so you can watch them close), plus sold,
  unsold (no bids, or reserve not met), draft and cancelled. Bids go through the real bidding service and
  closing through the real close service.
- Orders cover every status, payments use the stub test cards, and shipments cover every status (including
  failed: permanent and retries exhausted). Some shipments come with a simulation scenario preset
  (`flaky:2`, `timeout_after_commit`) so you can try a retry straight away.
- Emails, jobs and live broadcasts triggered while seeding are discarded.

**Warning:** `--reset` deletes **all** listings, bids, orders, payments, shipments, categories, stub
records and every user whose email ends in `@demo.test`. Solid Queue/Cache/Cable tables are not touched.
The script refuses to run in production.

## Using the app

- **Browsing:** the home page lists auctions. The *Active* tab shows listings still open for bidding; the
  *Closed* tab shows sold and unsold listings, plus listings past their end time that are still being
  finalized ("Ended, finalizing", usually for less than a minute). Filter by category, search titles and
  descriptions, and sort by ending soonest, newest or price.
- **Bidding** (signed-in bidders only; admins can't bid):
  - The first bid must be at least the starting price; after that, at least current price + minimum increment.
  - No bid may be more than the maximum bid (`auctions.max_bid_cents`, default $1,000,000). A listing's
    starting price, reserve and increment can't exceed it either.
  - You can't outbid yourself, except while the reserve isn't met: then the high bidder may raise their own
    bid to try to meet it. Bids are limited to 10 per minute per user.
  - The price, bid count and bid history update live for everyone viewing the item. Bidder names are
    masked (`J***e`). Your own "You're the high bidder" / "You've been outbid" banner is worked out in your
    browser. Your typed bid is never wiped by a live update.
  - The countdown is anchored to the server's clock. At zero the bid form disappears.
  - Once bidding is over, the banner reports the outcome instead: "You won this auction!", "You didn't win",
    "ended without meeting the reserve", or "This auction was cancelled" (for anyone who bid and still has
    the page open; bidders can't open a cancelled listing). It never asks for another bid after the end.
  - **Reserve price** (optional, hidden): the item page shows "Reserve met / not met", never the amount.
    If the reserve isn't met when the auction ends, the listing closes unsold and nobody wins.
  - **Soft close** (anti-sniping) is off by default. With `AUCTIONS_SOFT_CLOSE_MINUTES=N`, a bid in the last
    N minutes moves the end to N minutes from now.
- **My Activity** (`/my/activity`): what you're bidding on (winning or outbid), auctions you won that need
  payment (with the due date: 7 days after close, shown but not enforced), paid orders with shipping
  status and tracking, and auctions you didn't win.
- **Checkout:** from My Activity, *Pay now* asks for a US shipping address and a (test) card. The total is
  the winning bid plus a flat shipping rate. A declined card can be retried with any card.

## Payments (stub)

The gateway is `Payments::StubGateway` (`config.x.payment_gateway = :stub`). It keeps its own "remote"
records in `stub_payment_charges`. Use these card numbers (any expiry and CVC):

| Card | Result |
|---|---|
| `4242 4242 4242 4242` | Success |
| `4000 0000 0000 0002` | Declined (`card_declined`) |
| `4000 0000 0000 9995` | Declined (`insufficient_funds`) |
| `4000 0000 0000 0119` | Timeout **before** charging (nothing is charged) |
| `4000 0000 0000 0259` | Timeout **after** charging (the charge exists but the response is lost) |
| anything else | Declined (`card_declined`) |

How it stays safe:

- Every attempt gets a new idempotency key and is recorded in `payment_attempts`. No gateway call is made
  inside a database transaction.
- Submitting the same form twice makes one gateway call. A paid order is never charged again.
- On a **timeout** the order waits in `payment_pending` ("We're confirming your payment. You won't be charged
  twice.") and no new payment is accepted. `Payments::ReconcileJob` asks the gateway about that attempt a
  minute later: if the charge exists the order is paid; if not, it is marked not charged and the winner is
  emailed to try again. If the gateway keeps timing out it retries with backoff; after 5 tries admins are
  emailed and the order is flagged on the dashboard to be settled by hand (*Mark paid* with the gateway
  reference, or *Mark not charged*). A sweep every 10 minutes re-checks unknown attempts older than 15 minutes.
- If the app is **interrupted mid-payment** (the process dies after calling the gateway but before recording the
  result), the attempt stays `pending`. After 15 minutes the same sweep marks it unknown and reconciles it with its
  original key, so the charge is found if it went through and is never made twice. Admins can also settle it by
  hand once it is 15 minutes old.
- The stub rejects a reused idempotency key with a different card or amount (`IdempotencyConflictError`).

## Shipping (stub)

After payment a shipment is created as `pending`. An admin clicks **Request shipment** (or set
`SHIPPING_AUTO_REQUEST=true`), which queues `Shipping::RequestLabelJob`. The job calls
`Shipping::StubProcessor`, which keeps its "remote" records in `stub_shipping_records`. The flow is
`pending → requested → label_created → in_transit → delivered` (the last two by hand in the back office;
delivery marks the order `fulfilled`), with side exits `failed` and `cancelled`. Domestic (US) only, one
default parcel size from config.

**Simulation scenarios** (outside production). Pick one per shipment from the dropdown on the shipment
page, or globally with `SHIPPING_STUB_SCENARIO`:

| Scenario | Stub behaviour | What the app does |
|---|---|---|
| `success` (default) | Returns a tracking number | `label_created` on attempt 1 |
| `slow` | Sleeps `SHIPPING_STUB_SLOW_MS` (default 3000), then succeeds | Succeeds |
| `timeout` | Always times out | 5 `timeout` attempts, then `failed`, admins emailed |
| `timeout_after_commit` | Creates the label, then times out (response lost) | The retry with the same key gets the **same** tracking number; one remote label |
| `flaky:1`, `flaky:2`, `flaky:3` | Temporary error for the first N calls on a key, then succeeds | N `transient_error` attempts, then success |
| `permanent_failure` | Rejects the address (`invalid_address`) | One `permanent_error` attempt, no retry, `failed` |
| `duplicate` | Returns "already exists" with the existing label | Treated as success (`duplicate` outcome) |

`SHIPPING_STUB_LATENCY_MS` adds a delay to every call.

**Retries and idempotency keys.** Every call writes a `shipment_attempts` row (outcome, duration, key used),
shown as a timeline on the shipment page. The key is `shipment-<id>-g<generation>`. Using the same key
with the same address always returns the same label; the same key with a different address is an
`idempotency_conflict`. An admin can **Retry** a failed shipment:

- after timeouts/temporary errors: the **same** key, so a label made by a lost response is recovered, not duplicated;
- after a permanent failure **and an address edit**: a **new** key (`-g2`, `-g3`, …);
- after a permanent failure without an address edit: the same key (it will fail the same way);
- after an `idempotency_conflict` (the provider holds a different request under the key, which may have made a
  label): plain Retry conflicts again. Check with the carrier for an existing label, then use **Retry with a new
  key** (asks for confirmation) or edit the address and Retry. The key never changes on its own after a conflict.

Each key always carries the same request: the first call under a key saves the address and parcel it sent
(`shipments.request_payload`), and every retry under that key resends exactly that, even if the address or the
parcel setting changed since. A new key saves a fresh copy.

The address can be edited only while the shipment is `pending` or after a **permanent** failure. After a
timeout, temporary error or stuck request the provider may already have a label for the old address under the
current key, so retry first; if that ends in a permanent failure, the address can then be fixed. Overlapping
calls with the same key get the same label from the stub.

**Stuck shipments.** `Shipping::ReconcileJob` runs every 10 minutes and re-queues shipments still `requested`
30 minutes after their last attempt. After 3 such re-queues the shipment is marked `failed` ("stuck, reconcile
limit reached") and admins are emailed.

## Back office

Admins see **Back office** in the header (`/admin`):

- **Dashboard:** active listings, ending in 24h, orders awaiting payment, payments pending confirmation
  (highlighted when some need settling by hand), paid orders awaiting shipment, failed shipments
  (highlighted), and total raised (paid and fulfilled orders; refunded orders don't count).
- **Listings:** create (as a draft, with up to 10 JPEG/PNG/WebP photos of up to 10 MB each), edit, publish
  (starts the auction), cancel (draft or active only; bidders are emailed), delete drafts. Once a listing has
  bids, its prices are locked and its end time can only move later. Bid history with full names.
- **Categories:** create, edit, delete (blocked while the category has listings).
- **Orders:** filter by status; see payment attempts and the address; cancel an unpaid order; settle a stuck
  payment by hand; **mark refunded** (paid orders, note required; the refund itself happens in the gateway,
  outside the app; a shipment without a label, whether pending, requested or failed, is cancelled and its queued
  label job does nothing). If the label request was already in flight, the label it returns is kept on the
  cancelled shipment, flagged on the shipment page, and admins are emailed to void it with the carrier.
- **Shipments:** request, retry, edit address, mark in transit / delivered, choose a simulation scenario,
  attempt timeline with keys.
- **Users:** search, view bids and orders, promote/demote admins.
- **API tokens:** create (the token is shown once), list, revoke.
- **Jobs:** Mission Control – Jobs at `/admin/jobs` (queues, failed jobs, retries), behind the same admin check.
- Sent emails in development: `/letter_opener`.

## Admin API

Read-only REST at `/api/v1/admin` and GraphQL at `POST /api/v1/graphql`. Both use bearer tokens created in
**Back office → API tokens** (the token belongs to you and works only while you're an admin). GraphQL example:

```bash
curl -X POST http://localhost:3000/api/v1/graphql \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  --data '{"query":"{ listings { id title currentPrice } stats { raised activeListings } }"}'
```

REST example:

```bash
curl -H "Authorization: Bearer $TOKEN" http://localhost:3000/api/v1/admin/stats
```

Endpoints, filters, pagination and error format: [docs/api.md](docs/api.md).

## Configuration

Settings live in `config/initializers/auction.rb` (`config.x.*`):

| Setting | Env var | Default |
|---|---|---|
| `shipping.flat_rate_cents` | `SHIPPING_FLAT_RATE_CENTS` | `1000` ($10.00) |
| `shipping.allowed_countries` | `SHIPPING_ALLOWED_COUNTRIES` (comma-separated) | `US` |
| `shipping.default_parcel` | | 1000 g, 30×20×10 cm |
| `shipping.auto_request_shipment` | `SHIPPING_AUTO_REQUEST` (`true`/`false`) | `false` |
| `shipping.retry_attempts` | | `5` (label job attempts before `failed`) |
| `shipping.stuck_after` | | 30 minutes |
| `shipping.reconcile_limit` | | `3` (sweeper re-queues before `failed`) |
| `shipping_stub.scenario` | `SHIPPING_STUB_SCENARIO` | `success` |
| `shipping_stub.latency_ms` | `SHIPPING_STUB_LATENCY_MS` | `0` |
| `shipping_stub.slow_ms` | `SHIPPING_STUB_SLOW_MS` | `3000` |
| `shipping_processor` | | `:stub` |
| `auctions.soft_close_minutes` | `AUCTIONS_SOFT_CLOSE_MINUTES` | unset (off) |
| `auctions.payment_window_days` | `AUCTIONS_PAYMENT_WINDOW_DAYS` | `7` |
| `auctions.max_bid_cents` | `AUCTIONS_MAX_BID_CENTS` | `100000000` ($1,000,000) |
| `payment_gateway` | | `:stub` |
| `payments.reconcile_limit` | | `5` |
| `payments.sweep_after` | | 15 minutes (also how long before a `pending` attempt counts as interrupted) |
| `rate_limit_store` | | `Rails.cache` (a memory store in tests) |

Other env vars: `APP_TIME_ZONE` (default `Eastern Time (US & Canada)`; times are stored in UTC),
`MAILER_FROM` (default `auctions@example.org`), and the `POSTGRES_*` variables above.

Rate limits: sign-in, sign-up and password reset 10 per 3 minutes per IP; bids and payment submissions
10 per minute per user; the API 300 per minute per token.

## Background jobs

Solid Queue runs the jobs (`bin/jobs`, started by `bin/dev`). Queues: `default`, `shipping`, and Action Mailer's.

| Job | When |
|---|---|
| `Listings::CloseJob` | At each listing's end time (scheduled on publish and when the end moves) |
| `Listings::CloseExpiredJob` | **Recurring, every minute**: closes any active listing past its end (safety net). A listing that fails to close is reported (`Rails.error`) and skipped, so the rest still close |
| `Payments::ReconcileJob` | 1 minute after a payment timeout, then with backoff |
| `Payments::SweepUnknownJob` | **Recurring, every 10 minutes**: re-checks unknown payments older than 15 minutes, and reconciles interrupted (still pending) ones |
| `Shipping::RequestLabelJob` | On "Request shipment" / retry; one at a time per shipment, retries timeouts and temporary errors |
| `Shipping::ReconcileJob` | **Recurring, every 10 minutes**: re-queues stuck shipments, fails them at the cap |

The recurring schedule is in `config/recurring.yml`. All jobs are safe to run twice.

## Testing

```bash
bin/rails test                     # unit, integration, job and mailer tests (parallel)
bin/rails test test/models/listing_test.rb:42
bin/rails test:system              # browser tests (headless Chrome)
bin/rails coverage:check           # merge results and enforce the minimum
bin/ci                             # everything CI runs: lint, security scans, tests, coverage, seeds
```

- Coverage (SimpleCov) is written to `coverage/index.html`. Results from parallel workers and from system
  tests are merged. The minimum line coverage is in `.coverage_minimum` (currently **98%**) and is never
  lowered. `bin/rails coverage:check` enforces it; `COVERAGE_CHECK=1 bin/rails test` also fails the run below it.
- Lint and security, as in CI: `bin/rubocop`, `bin/brakeman --no-pager`, `bin/bundler-audit`, `bin/importmap audit`.
- Tests use fixtures (`test/fixtures`) and helpers (`test/test_helpers`), never demo seed data.
- GitHub Actions runs scans, lint, tests, system tests and a final coverage merge.
