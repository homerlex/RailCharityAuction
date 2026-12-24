# Initial Offering: Charity Auction Site (Plan)

An eBay-style charity auction site. Admins run the listings, users sign up and bid, winners pay
(stubbed gateway) and give a shipping address, and admins handle fulfilment from a back office
driven by an async (stubbed) shipping processor. There is also a read-only admin JSON API.

## 0. Starting point and stack decisions

Current state: a fresh Rails 8.1 app (PostgreSQL, Propshaft, importmap, Turbo/Stimulus,
Solid Queue/Cache/Cable, Minitest + Capybara, jbuilder). The schema is empty, so there is nothing
to migrate. CI (`.github/workflows/ci.yml`) runs scans, lint and unit tests. Commit `970c979`
removed the system-test job, and it is re-added with the first system test (§12). *(Done: CI now has
`test`, `system-test` and a final `coverage` job.)*

| Concern | Decision | Why |
|---|---|---|
| Auth | Rails 8 built-in authentication generator (`bin/rails g authentication`) + `bcrypt`, plus our own sign-up controller | First-party, no Devise dependency, session-based |
| Roles | `users.role`: `bidder` (default), `admin` | Two roles are enough for v1. No public path can set `admin` |
| Enums | **String-backed** enums with a DB `CHECK` constraint listing the allowed values | Readable in psql and the API. Cost is negligible |
| Money | Integer cents columns (`*_cents`, `bigint`) + a small `Money` formatting helper. DB `CHECK` constraints on amounts | No float rounding errors; no overflow |
| Pagination | `pagy` gem | Fast, works for both HTML and API |
| Jobs | Solid Queue (already installed) | Required. Also handles recurring jobs (`config/recurring.yml`) |
| Images | Active Storage (`image_processing` already in Gemfile) | eBay-style listings need photos |
| Live updates | Turbo Streams over Solid Cable (neutral content only, see §3.3) | Current price and bid count update live on the item page |
| API auth | Hashed bearer tokens (`api_tokens` table), admin only | Simple and revocable. No OAuth in v1 |
| Tests | Minitest (already set up, parallel) + `simplecov` | Stays with the framework default |
| Time | Store UTC, show in the app time zone (configurable, default `Eastern Time (US & Canada)`) | |

New gems: `bcrypt`, `pagy`, `mission_control-jobs`, `faker` (development + test, used by the demo seed script), `simplecov` (test). Optional: `letter_opener_web` (dev).

App config (`config/initializers/auction.rb`, `config.x.*`):
- `shipping.flat_rate_cents`, `shipping.allowed_countries` (default `["US"]`), `shipping.default_parcel` (`weight_grams`, `length_cm`, `width_cm`, `height_cm`)
- `shipping.auto_request_shipment` (default `false`), `shipping_stub.scenario`, `shipping_stub.latency_ms`
- `auctions.soft_close_minutes` (default `nil` = off), `auctions.payment_window_days` (default 7),
  `auctions.max_bid_cents` (default 100,000,000 = $1,000,000)
- `payment_gateway` (`:stub`)
- `rate_limit_store` (`Rails.cache` normally, `ActiveSupport::Cache::MemoryStore.new` in test, because the test env cache is `:null_store`)

---

## 1. Domain model

```
User ──< Bid >── Listing >── Category
 │                  │
 │                  ├── has_many_attached :photos
 │                  ├── high_bid (Bid)          ← highest bid so far, not necessarily a winner
 │                  └── has_one Order           ← exists only if the listing sold; order.user is the winner
 │                          ├── has_many PaymentAttempts (gateway calls, audit)
 │                          └── has_one Shipment
 │                                  └── has_many ShipmentAttempts (processor calls, audit)
 └──< ApiToken
```

**Winner rule:** `high_bid` is always just the highest bid. A listing has a **winner only if its status
is `sold`**, and the winner is `order.user`. Every winner and loser view (My Activity, admin, API)
comes from the order, never from `high_bid` alone.

### Tables

**users**
- `name` (string, null: false), `email_address` (string, unique index, normalized with
  `normalizes :email_address, with: ->(e) { e.strip.downcase }` as the auth generator does), `password_digest`
- `role` (string, default `bidder`, CHECK in `bidder|admin`), `must_change_password` (bool, default false)
- timestamps

**sessions**: from the Rails auth generator (`user_id`, `ip_address`, `user_agent`).

**categories**
- `name` (unique), `slug` (unique), `description`, `position`

**listings**
- `title` (null: false), `description` (text, null: false, plain text), `category_id` (FK, null: false)
- `starting_price_cents` (null: false), `min_increment_cents` (default 100), `reserve_price_cents` (nullable, hidden from bidders)
- `current_price_cents` (denormalized), `bids_count` (counter cache)
- `ends_at` (null: false), `published_at`, `closed_at`
- `status` (string): `draft` → `active` → `sold` | `unsold`, plus `cancelled` (from `draft` or `active` only).
  `sold` and `unsold` together make up the `closed` scope.
- `high_bid_id` (nullable FK)
- `created_by_id` (admin user FK)
- Indexes: `(status, ends_at)`, `category_id`
- CHECKs: `starting_price_cents > 0`, `min_increment_cents > 0`,
  `current_price_cents >= starting_price_cents`, `reserve_price_cents IS NULL OR reserve_price_cents >= starting_price_cents`
- There is no scheduled start in v1. **Publishing (`draft` → `active`) is the start.**

**bids**
- `listing_id`, `user_id`, `amount_cents`, timestamps
- One **unique** index `(listing_id, amount_cents)`. Postgres reads it in either direction, so it also
  serves "highest bid" lookups. It backs up the row lock: two bids of the same amount can't both exist.
- CHECK: `amount_cents > 0`

**orders**: created when a listing closes as `sold`. This is the record the winner pays for.
- `listing_id` (unique), `user_id` (winner), `amount_cents` (winning bid)
- `shipping_cents` (flat rate from config), `total_cents`
- `status` (string):
  `awaiting_payment` → `payment_pending` (outcome unknown, being confirmed) → `paid` → `fulfilled`,
  with `payment_failed` (can retry, goes back through `payment_pending`), `cancelled` (unpaid only),
  `refunded` (manual, paid only)
- Shipping address (snapshotted on the order when payment is submitted): `ship_name`, `ship_line1`,
  `ship_line2`, `ship_city`, `ship_region`, `ship_postal_code`, `ship_country` (must be in `allowed_countries`)
- `paid_at`, `payment_reference` (gateway charge id)
- `payment_due_at` (`closed_at` + `payment_window_days`; shown to the user, not enforced in v1)
- `refunded_at`, `refund_note`, `refunded_by_id`

**payment_attempts**: one row per charge attempt (audit and idempotency)
- `order_id`, `idempotency_key` (unique, **new for every attempt**), `form_token` (unique, collapses double submits)
- `source_fingerprint` (SHA256 of the card token, never the token itself), `amount_cents`
- `status` (string): `pending` → `succeeded` | `declined` | `unknown` (timed out) → (after reconcile) `succeeded` | `not_charged`
- `gateway_reference`, `error_code`, `error_message`, `response` (jsonb, internal only), `reconcile_count`

**shipments**
- `order_id` (unique), `status` (string):
  `pending` → `requested` → `label_created` → `in_transit` → `delivered`,
  with side exits `failed` and `cancelled`
- `carrier`, `tracking_number` (unique where not null)
- `idempotency_key` (unique, null: false), `key_generation` (int, default 1). The key changes only
  after a permanent failure plus an address change, or by an admin's explicit choice after an
  idempotency conflict (§6.5).
- `request_payload` (jsonb, nullable): the address and parcel sent under the current key, saved by the
  first call under it and resent by every retry; cleared when the key changes (§6.5).
- `attempts_count`, `reconcile_count`, `last_error`, `last_error_kind` (`timeout|transient|permanent`),
  `last_attempted_at`, `requested_at`, `shipped_at`, `delivered_at`
- `simulate_scenario` (string, nullable; non-production only, see §6)

**shipment_attempts**: one row per call to the shipping processor
- `shipment_id`, `attempt_number`, `idempotency_key` (the key used for this call),
  `outcome` (`success|duplicate|timeout|transient_error|permanent_error|idempotency_conflict`),
  `duration_ms`, `response` (jsonb, internal only), `error_message`, timestamps

**api_tokens**
- `user_id`, `name`, `token_digest` (SHA256, unique), `last_used_at`, `expires_at`, `revoked_at`

**Stub-only tables.** These play the remote provider's own database, so idempotency and lost
responses can be observed and tested.
- `stub_payment_charges`: `idempotency_key` (unique), `request_fingerprint`, `outcome`, `reference`, `amount_cents`
- `stub_shipping_records`: `idempotency_key` (unique), `request_fingerprint` (hash of address + parcel),
  `tracking_number`, `carrier`, `call_count`

---

## 2. Admin creation script

`bin/create_admin` (a thin wrapper) → `Admin::Creator` service (easy to unit test).

```bash
bin/create_admin --name "Jane Doe" --email jane@example.org
# or
bin/rails "admin:create[Jane Doe,jane@example.org]"
```

Behaviour:
- Validates both arguments are present and the email is well formed. Exits non-zero with usage text otherwise.
- **Idempotent**: if the email already exists, promote that user to admin and report it. No duplicate is created.
- For a new user, generates a strong random password, sets `must_change_password: true`, and prints
  the password **once** to stdout. The user must change it before using the app (§3.1).
- Optional `--password-from-stdin` for automation, so the password does not show up in shell history.
- Tests: new admin, promote existing, invalid email, missing args.

The admin role is **never** settable through the sign-up form or any web params. Strong
parameters exclude `role`, and a test asserts this.

---

## 3. Public / bidder features

The auth generator puts `require_authentication` on every page by default. Public pages (listings
index and show, sign-up, sign-in, password reset) declare `allow_unauthenticated_access`.

### 3.1 Sign up / sign in
- `GET/POST /sign_up`: name, email, password, password confirmation.
- Sign in, sign out, and password reset come from the Rails auth generator (mailer included).
- `rate_limit` on sign-in, sign-up, and password reset (keyed by IP, using `config.x.rate_limit_store`).
- **Forced password change applies everywhere**: a `before_action` in `ApplicationController` sends a
  user with `must_change_password` to the change-password page from any page, not just after sign-in.
- Changing a password (forced or voluntary) **ends all of the user's other sessions**.

### 3.2 Listings index: `GET /listings` (also the root)
- Paginated (Pagy, 24 per page), card grid: photo, title, category, current price, bid count, time left, "Reserve not met" badge when it applies.
- Tabs: **Active** (the default) / **Closed**. "Ending soon" is a sort, not a tab.
- Filters: category (sidebar or chips), keyword search (`ILIKE` on title/description, with input escaped through `sanitize_sql_like`).
- Sort: ending soonest (default), newly listed, price low→high / high→low.
- Shows `active`, `sold` and `unsold` listings. Drafts and cancelled listings are admin-only.
- **Ended but not yet closed:** a listing past `ends_at` whose close job hasn't run (up to about a
  minute) is treated as ended everywhere. The UI and queries use `ends_at`, not only `status`:
  the Active tab is `active AND ends_at > now`, and the card and detail page show "Ended, finalizing".

### 3.3 Item detail: `GET /listings/:id`
- Photo gallery, description (plain text rendered with `simple_format`, which escapes HTML), category,
  starting price, current price, bid count, reserve status ("Reserve not met" / "Reserve met", never the amount), and bid history.
- **Bidder masking:** first and last character with `***` between (`J***e`). Names of 1 or 2 characters show the first character plus `***`. Admins see full names in the back office and API.
- **Countdown:** the server renders `ends_at` and `remaining_seconds`. The Stimulus countdown uses
  `remaining_seconds` measured from page load, so a wrong client clock doesn't matter. At zero it hides the bid form and shows "Ended, finalizing".
- Bid form: amount, pre-filled with the minimum next bid (`current_price + min_increment`, or the
  starting price if there are no bids). A guest sees "Sign in to bid". Admins see no form (they can't bid).
- A bid above `auctions.max_bid_cents` is rejected (`TooHigh`); listing prices (starting, reserve, increment)
  are capped at the same value. The cap is config, so it is checked in the model and service; the database
  side is that money columns are `bigint`, so no allowed amount plus shipping can overflow.

**Live updates.** The shared broadcast carries **only content that looks the same to every viewer**:
- A Turbo Stream on `[listing]` replaces the price/count panel and the bid history. The panel holds
  data attributes `data-high-bidder-id`, `data-min-next-bid-cents`, `data-ends-at`, `data-reserve-met`,
  `data-status` and `data-biddable`.
- The **personal banner** ("You're the high bidder" / "You've been outbid") is computed in the browser
  by a `bid-status` Stimulus controller. It compares `data-high-bidder-id` with the current user's
  id, which sits in a `<meta>` tag. No per-user stream is needed.
- Once bidding is over (the panel is not biddable, or the countdown reached zero) the banner reports the
  outcome from `data-status` and never asks for a bid: won / didn't win (`sold`), no winner or reserve not met
  (`unsold`), cancelled (`cancelled`, seen only by viewers already on the page), or "ended, being finalized"
  while the listing is still `active` past `ends_at`.
- **The broadcast never replaces the bid form.** The Stimulus controller updates only the input's
  `min` and its hint text, so whatever the user is typing is kept. If the typed amount is now too low,
  the server rejects it with a clear message.

**Bid placement (`Bids::Place` service)**: correctness matters most here.
```ruby
previous_high_bidder = nil
listing.with_lock do               # SELECT ... FOR UPDATE on the listing row
  raise Closed     unless listing.active? && Time.current < listing.ends_at
  raise AdminBid   if user.admin?
  raise TooLow     if amount < listing.minimum_next_bid_cents
  raising_own = listing.high_bid&.user_id == user.id
  raise AlreadyHigh if raising_own && listing.reserve_met?   # may raise own bid only while reserve unmet
  previous_high_bidder = listing.high_bid&.user unless raising_own   # captured INSIDE the lock
  bid = listing.bids.create!(user:, amount_cents: amount)
  listing.current_price_cents = amount
  listing.high_bid = bid
  listing.extend_for_soft_close!(Time.current)         # no-op when soft close is off
  listing.save!
end
# after commit:
broadcast neutral panel + history
OutbidMailer.outbid(previous_high_bidder, listing).deliver_later if previous_high_bidder
Listings::CloseJob.set(wait_until: listing.ends_at).perform_later(listing.id) if ends_at changed
```
- **Raising your own bid:** the high bidder can't bid again, except while the hidden reserve is not met.
  Then they may raise their own bid (still at least current price + increment) to try to meet it. No outbid
  email is sent in that case. Their banner reads "You're the high bidder, but the reserve isn't met yet…"
  (the panel carries a viewer-neutral `data-reserve-met`).
- `rate_limit` on bid creation, **keyed by user id** (e.g. 10/min).
- **Soft close / anti-sniping** (built, off by default): a bid in the last N minutes moves `ends_at`
  to now + N minutes. A new `CloseJob` is enqueued for the new end. The original job still fires at
  the old time and does nothing, because `Listings::Close` checks expiry (§4).

### 3.4 My Activity / status page: `GET /my/activity`
Everything here comes from orders and bids, never from `high_bid` alone on a closed listing:
1. **Bidding**: active listings the user has bid on, marked *Winning* or *Outbid*, their highest bid, current price, time left, reserve badge.
2. **Won, awaiting payment**: the user's orders in `awaiting_payment` / `payment_failed` with a **Pay now** button and the due date.
   Orders in `payment_pending` show "Confirming your payment…".
3. **Paid / shipping**: orders with shipment status, carrier, tracking number, and a timeline.
4. **Not won**: closed listings the user bid on that have no order for this user. This includes
   `unsold` listings, labelled "Reserve not met" even when this user had the high bid.

### 3.5 Checkout: `GET/POST /orders/:id/payment`
- Scoped to `Current.user.orders`. Allowed only while the order is `awaiting_payment` / `payment_failed`.
- Form: shipping address (prefilled from the user's last order; country is a select of `allowed_countries`),
  stub card fields, and a hidden one-time `form_token`.
- Shows the bid amount, flat shipping, and the total.
- Outcomes (details in §5):
  - **Succeeded** → order `paid`, a `Shipment` is created as `pending` (and requested right away if
    `auto_request_shipment` is on), a receipt email goes out, redirect to My Activity.
  - **Declined** → order `payment_failed`, an error is shown, the user can retry (with any card).
  - **Unknown (timeout)** → order stays `payment_pending`. The user sees "We're confirming your
    payment. You won't be charged twice." `Payments::ReconcileJob` settles it.
- `rate_limit` on payment submission, keyed by user id.

---

## 4. Auction lifecycle (closing)

- When a listing is published (`active`): enqueue `Listings::CloseJob.set(wait_until: ends_at).perform_later(listing.id)`.
- **Safety net**: a recurring `Listings::CloseExpiredJob` in `config/recurring.yml` runs every minute
  and closes any `active` listing past `ends_at`. This covers lost jobs and changes to `ends_at`.
  Each listing is closed on its own: one that raises is reported through `Rails.error` and skipped, so it
  can't stop the rest of the sweep. It stays `active` past `ends_at` and is retried on the next run.
- The `Listings::Close` service is **idempotent**:
  - Locks the listing. Returns without doing anything unless the listing is `active` and `ends_at <= now`
    (so an early job after a soft-close extension does nothing).
  - If there is a `high_bid` and (no reserve, or `high_bid.amount_cents >= reserve_price_cents`):
    status `sold`, create the `Order` (unique `listing_id` makes a duplicate impossible).
  - Otherwise: status `unsold`. `high_bid_id` is **kept** as the record of the highest bid, but there is no winner.
  - Sets `closed_at`. After commit, enqueues the won / not-won emails (not-won covers "reserve not met").
- **Admin editing rules:**
  - Draft: everything can be edited.
  - Active with **no bids**: everything can be edited. Changing `starting_price_cents` also sets `current_price_cents`.
  - Active **with bids**: `starting_price_cents`, `min_increment_cents` and `reserve_price_cents` are
    locked, and `ends_at` can only move later. Title, description, category and photos stay editable.
    A changed `ends_at` enqueues a new `CloseJob`.
  - `Listings::Update` checks these rules, and that the listing is still `draft`/`active`, under the listing lock:
    a listing that closed or was cancelled after the edit page loaded is refused with the admin's input kept.
- **Cancelling:** only `draft` or `active` listings can be cancelled, and bidders are notified.
  A `sold` listing is never cancelled. Its order is handled instead: cancel it if unpaid, or mark it refunded if paid (§7).

---

## 5. Payment processor (stub)

Interface (adapter pattern so a real gateway such as Stripe can be added later):
```ruby
module Payments
  class Gateway   # abstract
    # => Result(status: :succeeded|:declined, reference:, error_code:, raw:)
    # raises Payments::TimeoutError / Payments::GatewayError for transport problems
    def charge(amount_cents:, currency:, source_token:, idempotency_key:, metadata: {}) = raise NotImplementedError
    # => Result or nil (gateway has no charge for this key). Used to settle unknown outcomes.
    def fetch_charge(idempotency_key:) = raise NotImplementedError
  end
end
```
- `Payments::StubGateway` is selected by `config.x.payment_gateway = :stub` (the only option in v1).
  It keeps its "remote" state in `stub_payment_charges`.
- **Magic test cards** that pick the outcome:
  - `4242 4242 4242 4242`: success
  - `4000 0000 0000 0002`: declined (`card_declined`)
  - `4000 0000 0000 9995`: declined (`insufficient_funds`)
  - `4000 0000 0000 0119`: timeout **before** charging (nothing recorded remotely, raises `TimeoutError`)
  - `4000 0000 0000 0259`: timeout **after** charging (charge recorded remotely, then raises `TimeoutError`). This is the lost-response case.
- **Stub idempotency:** the same key and same request returns the stored result without charging
  again. The same key with a **different** request (different card or amount) raises
  `Payments::IdempotencyConflictError`, as real gateways do.

### `Payments::Charge` flow (no gateway call inside a DB transaction)
1. **Lock the order, check, record, commit.**
   - Already `paid` → return success. No gateway call.
   - `payment_pending` → return "still confirming". No new charge while an earlier result is unknown.
   - An attempt with this `form_token` already exists → return that attempt's result (double submit).
   - Otherwise snapshot the address onto the order, insert a `pending` attempt with a **new**
     `idempotency_key` (`order-<id>-<uuid>`) and the `source_fingerprint`, set the order to `payment_pending`, and commit.
2. **Call the gateway** with no lock or transaction open.
3. **Lock again and record the result.**
   - Succeeded → attempt `succeeded`, order `paid` (`paid_at`, `payment_reference`), create the shipment.
   - Declined → attempt `declined`, order `payment_failed`.
   - Timeout / gateway error → attempt `unknown`, order stays `payment_pending`.
     Enqueue `Payments::ReconcileJob.set(wait: 1.minute).perform_later(attempt.id)`.

Every attempt uses a **new key**. A key is never reused with a different card, so changing the card
after a decline is always safe. A retry after a timeout can't happen until the earlier attempt is settled.

### `Payments::ReconcileJob` (settles unknown outcomes)
- Calls `fetch_charge(idempotency_key:)` for an `unknown` attempt.
  - Found and succeeded → attempt `succeeded`, order `paid`, shipment created, receipt sent.
  - Not found → attempt `not_charged`, order `payment_failed`, "please try again" email sent.
  - Times out again → `reconcile_count += 1`, retry with backoff.
- After 5 reconcile tries the order stays `payment_pending`, it is flagged on the admin dashboard,
  and admins get an alert. An admin settles it by hand (mark paid with a reference, or mark not charged).
- A recurring sweep (every 10 minutes) picks up `unknown` attempts older than 15 minutes, in case a job was lost.
- **Interrupted calls:** an attempt still `pending` after 15 minutes means the process died between the gateway
  call and recording its result (the gateway call itself times out in seconds). The same sweep marks it `unknown`
  and reconciles it right away with its original key, so a charge that went through is found and never repeated.
  An admin's manual settle also accepts such an attempt; a `pending` attempt newer than that may still be in
  flight and is left alone.
- Idempotent: an attempt that is no longer `unknown` is skipped.

---

## 6. Shipping processor (async stub on Solid Queue)

### 6.1 Flow
1. Payment succeeds → `Shipment` created as `pending` with `idempotency_key` = `shipment-<id>-g1`.
2. Admin reviews the paid order in the back office and clicks **Request shipment** (or it happens
   automatically when `auto_request_shipment` is on). The shipment moves to `requested`
   (`requested_at` set) and `Shipping::RequestLabelJob.perform_later(shipment.id)` is enqueued.
3. The job calls `Shipping::Processor#create_shipment(idempotency_key:, address:, parcel:)`.
   `address` comes from the order snapshot. `parcel` is `config.x.shipping.default_parcel` in v1
   (weight and size per listing come later).
4. Success → the shipment becomes `label_created`, stores `tracking_number` and `carrier`, and emails the winner the tracking info.
5. Admin later marks it `in_transit` → `delivered` by hand in the back office. Each transition is
   validated, and delivery marks the order `fulfilled`.

Domestic only in v1: `ship_country` must be in `allowed_countries` (default `["US"]`). International shipping and customs are out of scope.

### 6.2 Processor interface
```ruby
module Shipping
  class Processor  # abstract
    # => Result(tracking_number:, carrier:, duplicate: false, raw:)
    # raises Shipping::TimeoutError, Shipping::TransientError        (retryable)
    # raises Shipping::PermanentError (e.g. invalid_address)         (not retryable)
    # raises Shipping::IdempotencyConflictError < PermanentError      (same key, different payload)
    def create_shipment(idempotency_key:, address:, parcel:) = raise NotImplementedError
  end
end
```
`Shipping::StubProcessor` stores its "remote" state in `stub_shipping_records`:
- The same key with the same payload **always returns the same tracking number** and increments `call_count`.
- The same key with a **different payload** (e.g. an edited address) raises
  `IdempotencyConflictError`, as real providers do. This is why the key changes after an address
  edit (§6.5).
- Calls with the same key are atomic: the record is locked while the call checks for a label and issues
  one, so two overlapping calls get the same label (the second waits and replays it). Errors the scenario
  simulates are raised after the lock is released, so the call count and any label stay recorded.

### 6.3 Simulation scenarios
Chosen per shipment (back office dropdown, hidden in production) or globally through
`SHIPPING_STUB_SCENARIO` / `config.x.shipping_stub.scenario`. Optional `SHIPPING_STUB_LATENCY_MS` adds a sleep.

| Scenario | Stub behaviour | Expected app behaviour |
|---|---|---|
| `success` (default) | Returns a tracking number right away | `label_created` on attempt 1 |
| `slow` | Sleeps for a configured time, then succeeds | Still succeeds. The concurrency lock outlasts the call (§6.4) |
| `timeout` | Always raises `TimeoutError` | Every attempt is logged as `timeout`. Retries with backoff, `failed` after 5, admin alerted |
| `timeout_after_commit` | **Records the label remotely, then raises `TimeoutError`** (the response is "lost") | The retry with the same key gets the *same* tracking number. Exactly one remote record. **This is the key idempotency test** |
| `flaky:N` | Raises `TransientError` for the first N calls on this key, then succeeds | N `transient_error` attempts, then success on attempt N+1 |
| `permanent_failure` | Raises `PermanentError` (`invalid_address`) | No retry. `failed` right away. Admin can fix the address and retry (new key) |
| `duplicate` | Returns "already exists" with the existing tracking number | Treated as success (`duplicate` outcome), stores that tracking number |

### 6.4 Job design (idempotency, retry, failure)
```ruby
class Shipping::RequestLabelJob < ApplicationJob
  queue_as :shipping
  # Solid Queue's default duration is 3 minutes, after which the lock expires. Set it well above the
  # longest possible call (including the `slow` scenario). The guards below still make overlap harmless.
  limits_concurrency to: 1, key: ->(shipment_id) { "shipment-#{shipment_id}" }, duration: 15.minutes

  retry_on Shipping::TimeoutError, Shipping::TransientError,
           wait: :polynomially_longer, attempts: 5 do |job, error|
    Shipping::MarkFailed.call(job.arguments.first, error, kind: :retries_exhausted)
  end
  discard_on ActiveRecord::RecordNotFound

  def perform(shipment_id)
    shipment = Shipment.find(shipment_id)
    attempt = shipment.record_attempt!   # under the lock: nil unless requested with no label (idempotent guard;
    return unless attempt                # also skips a shipment cancelled by a refund). Else count + log the key.
    payload = shipment.request_payload   # saved by the first call under this key (§6.5), never rebuilt
    result  = processor.create_shipment(idempotency_key: shipment.idempotency_key,
                                        address: payload["address"], parcel: payload["parcel"])
    shipment.with_lock do
      if shipment.requested? && shipment.tracking_number.blank?
        shipment.label_created!(tracking_number: result.tracking_number, carrier: result.carrier)
      elsif shipment.cancelled? && shipment.tracking_number.blank?    # refunded during the call (§7)
        shipment.update!(tracking_number: ..., carrier: ...)           # keep it; admins alerted to void it
      end                                                              # else lost a race: do nothing
    end
    attempt.finish!(result.duplicate ? :duplicate : :success, result)
  rescue Shipping::TimeoutError, Shipping::TransientError => e
    attempt&.finish!(e.is_a?(Shipping::TimeoutError) ? :timeout : :transient_error, e)
    shipment&.update!(last_error: e.message, last_error_kind: :timeout_or_transient)
    raise                                                                 # retry_on takes over
  rescue Shipping::PermanentError => e
    attempt&.finish!(e.is_a?(Shipping::IdempotencyConflictError) ? :idempotency_conflict : :permanent_error, e)
    Shipping::MarkFailed.call(shipment_id, e, kind: :permanent)          # no retry
  end
end
```
Guarantees:
- **Enqueuing or running twice is harmless**: the state guard, the concurrency key, the unique
  tracking number index, and the provider-side idempotency key each prevent a duplicate label.
- **No HTTP call inside a DB transaction**. The lock is taken only to write the result.
- **Every call writes a `shipment_attempts` row with its outcome**, including timeouts and temporary
  errors, so the back office shows the full retry history.
- Retry timing in tests: the `wait` setting is short in the test env. The tests use
  `perform_enqueued_jobs` and assert attempt counts and outcomes.

### 6.5 Manual retry and key rotation
Admins can retry a `failed` shipment (it moves back to `requested` and is enqueued again):
- **Last failure was a timeout or temporary error (retries ran out):** keep the **same** key. A label
  may exist remotely, and the same key gets it back instead of creating a second one.
- **Last failure was permanent (e.g. invalid address) and the admin edited the address:** **new key**
  (`key_generation += 1` → `shipment-<id>-g2`). A permanent rejection means no remote record exists,
  so a fresh key is safe, and the old key with a new payload would conflict anyway.
- **When the address can be edited:** only while `pending` (never sent) or after a **permanent** failure,
  the only case where the key rotates. After a timeout, temporary error or stuck request the provider may
  already hold a label for the old address under the current key, so the retry must resend the same
  payload; editing would cause an `idempotency_conflict` on that key. If the same-key retry ends in a
  permanent failure, the address can then be fixed and retried with a new key. Edits lock the order, then
  the shipment, and check this against the current status.
- **Permanent failure, address not edited:** retry is allowed with the same key, and the stub fails again the same way.
- **One key, one payload:** the first call under a key saves its address and parcel in `request_payload`; every
  retry under that key resends exactly that, even if the address or `shipping.default_parcel` changed since. A new
  key starts with no payload and saves the current one. So the app itself never causes an `idempotency_conflict`.
- **Idempotency conflict (last attempt `idempotency_conflict`):** the provider holds a different request under this
  key, which may have made a label. The key does **not** change on its own (a second label is worse than a stuck
  shipment). The shipment page explains this and offers **Retry with a new key** (with a confirmation that the admin
  checked with the carrier); editing the address and retrying also moves to a new key. Plain Retry conflicts again.

### 6.6 Stuck-shipment sweeper
A recurring `Shipping::ReconcileJob` (every 10 minutes) looks only at shipment rows, never at Solid Queue's tables:
- Picks shipments with `status = requested` and `COALESCE(last_attempted_at, requested_at) < now - 30 minutes`.
  30 minutes is well beyond the full retry window. Five attempts with `:polynomially_longer` take a few
  minutes, so a shipment still retrying normally is never picked up.
- Re-enqueues `RequestLabelJob` and increments `reconcile_count`. This is safe because of idempotency.
- **Cap:** at `reconcile_count >= 3` the shipment is marked `failed` (`last_error: "stuck, reconcile limit reached"`) and admins are alerted, so a job that keeps failing isn't re-enqueued forever.
- Each shipment is locked and checked again (`Shipment#stuck?`) before the count changes or it is failed: its
  label job may have finished between the query and that point.

---

## 7. Back office (`/admin`, admin-only)

`Admin::BaseController` calls `before_action :require_admin`. Separate layout with simple navigation.

- **Dashboard**: counts of active listings, listings ending in 24h, orders awaiting payment,
  **payments pending confirmation** (highlighted once past the reconcile limit), paid orders awaiting
  shipment, failed shipments (highlighted). Also total funds raised (paid orders minus refunded).
- **Categories**: CRUD (deletion blocked when listings exist).
- **Listings**: CRUD with photo upload, draft/publish, cancel (draft or active only), and the editing rules from §4.
  Filter by status/category. Shows the bid history with full names.
- **Orders / Payments**: list with filters by status. Detail page shows payment attempts, the address, and the winner. Actions:
  - Cancel an unpaid order (v1 does not move to the second-highest bidder).
  - Settle a stuck `payment_pending` order by hand: mark paid (enter the reference) or mark not charged.
  - **Mark refunded** (paid orders only): requires a note, sets `refunded_at`/`refunded_by`, and cancels
    the shipment if no label exists yet (`pending`, `requested` or `failed`). *The refund itself happens outside the app; there are no gateway refunds in v1.* This is the resolution path for an order whose shipment can't be fulfilled.
    The refund locks the order, then the shipment, and decides from the shipment's current state. A queued label
    job then finds the shipment cancelled and makes no call. If the job's processor call is already in flight, the
    label it returns is stored on the cancelled shipment (status stays `cancelled`), the shipment page flags it,
    and admins are emailed to void it with the carrier. A label made by a call whose response was lost
    (`timeout_after_commit`) after a refund isn't detected: the processor has no lookup in v1.
- **Shipments**: list filtered by status. Detail page has an attempt timeline (with the key used for
  each attempt), a "Request shipment" button, a "Retry" button on failed shipments (key rules from §6.5),
  address editing (only while `pending`, or `failed` after a permanent failure: §6.5), status transitions (in transit, delivered),
  and the scenario dropdown (non-production).
- **Users**: list and search, view a user's bids and orders. Promote or demote admin (cannot demote yourself or the last admin). `Admin::Roles` locks all admin rows
  in id order for each change and rechecks, against the current admins, that the acting user is still an admin and
  that one admin remains, so two admins demoting each other at once can't leave the site with none.
- **API tokens**: create (the plain token is shown once), list, and revoke.
- **Jobs**: Mission Control – Jobs mounted at `/admin/jobs`, to inspect the Solid Queue queues, failed
  jobs, and retries. It is protected by our admin check through
  `config.mission_control.jobs.base_controller_class = "Admin::BaseController"` with
  `config.mission_control.jobs.http_basic_auth_enabled = false`. A route constraint alone is not enough.

---

## 8. Admin API (read-only, v1)

Namespace `/api/v1/admin`, rendered with jbuilder. Auth: `Authorization: Bearer <token>`. The token
must belong to an admin and must not be revoked or expired. `last_used_at` is updated on use.
`ActionController::API`-style base controller (no CSRF/session).

**Every resource has an explicit field allowlist** in its jbuilder partial (no `json.merge! model.attributes`).
These are never returned: `password_digest`, `token_digest`, any `response`/`raw` jsonb column,
idempotency keys, `form_token`, `source_fingerprint`. Shipping addresses appear only on order and shipment endpoints.

| Endpoint | Notes |
|---|---|
| `GET /listings`, `/listings/:id` | filters: `status`, `category_id`, `ends_before/after`. Includes the current price, high bid, `reserve_met`, and `winner` (from the order; `null` unless `sold`) |
| `GET /listings/:id/bids` | full bidder info (unmasked for admins) |
| `GET /categories` | |
| `GET /users`, `/users/:id` | filter `role`, `q` |
| `GET /bids` | filters `user_id`, `listing_id` |
| `GET /orders`, `/orders/:id` | includes `payment_attempts` (status, amount, error code, timestamps only) |
| `GET /shipments`, `/shipments/:id` | includes `attempts` (number, outcome, duration, error message, timestamps). Filter `status` |
| `GET /stats` | totals: raised, active listings, pending payments, pending shipments, failed shipments |

Conventions: Pagy pagination with `meta: { page, per_page, total, next }` plus `Link` headers. Money
appears as both `amount_cents` and `amount` (formatted string). Timestamps are ISO 8601 UTC.
Errors use the shape `{ error: { code, message } }` with 401/403/404/422. A rate limit applies per token.
Documentation lives in `docs/api.md` with curl examples. In addition to the REST endpoints, `POST /api/v1/graphql`
provides read-only GraphQL queries for listings, a single listing, categories, and aggregate stats. It shares REST
authentication, token rate limits, and field allowlists; list results are capped at 100 records. GraphQL schema and
request examples are documented in `docs/api.md`.

*(Write endpoints, such as triggering a shipment retry through the API, are a likely next step but
not part of v1.)*

---

## 9. Notifications (ActionMailer, `deliver_later` through Solid Queue)

- Outbid, auction won (with pay link), auction not won (covers "reserve not met"), listing cancelled,
  payment receipt, payment failed / not charged, shipment label created (tracking), delivered.
- Admin alerts: shipment permanently failed or retries exhausted, shipment reconcile limit reached,
  payment still unknown after reconcile limit, shipping label created after the shipment was cancelled (§7).
- Dev: `letter_opener_web` at `/letter_opener`.

---

## 10. Security and authorization

- Default-deny authentication (the generator's `require_authentication`). Public pages opt out with
  `allow_unauthenticated_access`. Admin routes, Mission Control, and the API check the `admin` role.
- A user can only see and pay for their own orders (`Current.user.orders.find` → 404 otherwise). Tests cover this.
- `role` is never mass-assignable outside the admin user screen.
- Forced password change applies to every page. A password change ends the user's other sessions.
- `rate_limit` on auth (keyed by IP), bids and payment (keyed by user id), and the API (keyed by
  token). All use `config.x.rate_limit_store` so they actually count in tests.
- Search input is escaped with `sanitize_sql_like`.
- Uploads: custom validation on listing photos (content type `image/jpeg|png|webp`, at most 10 MB each, at most 10 per listing).
- Listing descriptions are plain text rendered with `simple_format` (HTML is escaped). There is no rich text in v1.
- API responses use explicit field allowlists (§8).
- Brakeman and bundler-audit are already in the Gemfile and run in CI.
- No real card data is stored. Only stub tokens (hashed fingerprints) and gateway references.

---

## 11. Seeds, demo data script and developer experience

### 11.1 Demo data script: `bin/seed_demo`
A script that fills a development database with realistic users and listings. It has enough items
per category to exercise pagination, which is 24 per page.

```bash
bin/seed_demo                                  # defaults: 200 items, 50 bidders
bin/seed_demo --items 500 --users 120          # bigger data set
bin/seed_demo --reset                          # wipe auction data first, then seed
bin/seed_demo --seed 42                        # same data on every run (default seed 1234)
bin/seed_demo --no-images                      # skip photo attachments (faster)
# also: bin/rails "demo:seed[200,50]"  and  bin/rails db:seed (calls it with defaults)
```

A thin wrapper around a `Seeds::Demo` service (`lib/seeds/demo.rb`), so it can be tested and reused from `db/seeds.rb`.

**Safety**
- **Refuses to run in production.** No override flag.
- `--reset` empties only the app's tables (listings, bids, orders, payment attempts, shipments, their
  attempts, stub tables, categories, and users ending in `@demo.test`). It asks for confirmation unless
  `--yes` is given. Solid Queue/Cache/Cable tables are not touched.
- Without `--reset` the script **adds** data. Users are found or created by email, so running it twice
  doesn't fail on duplicate users. Listings are added on each run.

**Users**
- Demo admin `admin@demo.test`. Bidders `bidder1@demo.test` … `bidderN@demo.test`, with names from Faker.
- Every demo account uses the password `password` (dev only) and has `must_change_password: false`.
  The script prints the logins when it finishes.
- A few "power bidders" bid on many items, so their My Activity page fills up and paginates. Most bidders bid on only a few.

**Categories and pagination coverage**
About 10 categories with an uneven spread, so every pagination case appears with the default 200 items:

| Share | Example categories | ≈ items at 200 | What it exercises |
|---|---|---|---|
| 25% | Art & Collectibles | 50 | Several pages in a single category (3+ pages of active items) |
| 18% | Experiences & Travel | 36 | Exactly 2 pages |
| 15% | Sports Memorabilia | 30 | 2 pages |
| 12% each | Home & Garden, Jewelry | 24 each | Edge case: exactly one full page (no page 2 for active items) |
| 8% | Electronics | 16 | Single page |
| 5% | Books & Signed Editions | 10 | Single page |
| 3% | Wine & Dining | 6 | Small category |
| 1 item | Vintage Toys | 1 | A single result |
| 0 | Services (empty) | 0 | Empty state |

The shares scale with `--items`. The "exactly one page" category is always sized to exactly 24
**active** items, whatever the total. The all-listings Active tab has 6+ pages at the default size.

**Listing mix** (shares of `--items`)
- ~70% **active**, with spread-out end times: some ending within the hour (to watch the countdown
  and test soft close), some today, some over the next 1 to 14 days. 2 or 3 end about 2 minutes after
  seeding, so the close job can be watched live.
- ~10% **sold**, ~6% **unsold** (half with no bids, half with the reserve not met), ~8% **draft**, ~6% **cancelled**.
- About 20% of listings have a reserve price. Prices range from $5 to $5,000 (skewed low), with increments of $1 to $50.
- Titles and descriptions are built from Faker plus a category word list, so they read believably and keyword search finds results.
- Bid counts range from 0 to 40 per listing (many with 0 to 3, a few "hot" items with 20+), so bid history and masking get exercised.

**Orders, payments and shipments** (built from the sold listings)
Spread across every order status (`awaiting_payment`, `payment_pending`, `payment_failed`, `paid`,
`fulfilled`, `refunded`) and every shipment status (`pending`, `requested`, `label_created`,
`in_transit`, `delivered`, `failed`, with `failed` covering both permanent and retries-exhausted).
Payment and shipment attempt rows are written to match, so the back-office timelines have content.
A few shipments come pre-set with a `simulate_scenario` (e.g. `flaky:2`, `timeout_after_commit`) so admins can try a retry right away.

**How it builds data (keeping the rules intact)**
- Active listings: bids go through `Bids::Place`, so `current_price_cents`, `high_bid`, and `bids_count` are always consistent.
- Closed listings: built with an end time in the past and bids written in time order (direct
  `insert_all` for speed, timestamps before `ends_at`, amounts strictly increasing by at least the
  increment). Then the **real `Listings::Close` service** runs, so `sold`/`unsold` and orders are decided by app logic, not hand-set.
- Paid orders go through `Payments::Charge` with the stub test cards. Shipment states after
  `requested` are set through the model's transition methods. The shipping processor isn't called, which keeps seeding fast.
- Close jobs are **not** enqueued for every listing during seeding. The every-minute sweeper handles them.
  Only the 2 or 3 "ending soon" demo listings get explicit `CloseJob`s.
- Photos: about 12 placeholder images in `db/seeds/images` are uploaded once as blobs and **reused**
  across listings (1 to 4 per listing), so 200 items don't mean 200 uploads.
- Deterministic: Faker and `Random` are seeded from `--seed`.
- Speed target: 200 items in under 30 seconds on a dev laptop (with images).

**Output**: a summary table with counts by category (active items and how many pages that makes),
by listing status, by order status, and by shipment status, plus the demo logins.

### 11.2 Other developer setup
- `db/seeds.rb` calls `Seeds::Demo` with its defaults (development only).
- **Tests do not use seeds.** They use small, focused fixtures (`test/fixtures`) plus factory-style
  helper methods in `test/test_helpers/` for complex cases, which keeps the suite fast and stable.
- `bin/dev` runs the web server plus `bin/jobs` (Solid Queue). Add `Procfile.dev`.
- README: see §11.3.

### 11.3 README.md, kept current
`README.md` is still the Rails placeholder. Phase 1 replaces it, and **every phase updates it in
the same change as the code**. A phase isn't done until the README describes what that phase built
(§13). The README documents only features that exist. Planned work stays in this plan, not the README.

Sections (each one added in the phase that introduces it):
- **Overview**: what the app does, plus a **Features** checklist naming each feature built so far and the phase it shipped in.
- **Requirements and setup**: Ruby version, Postgres (env vars from `config/database.yml`), `bin/setup`, `bin/dev` (web + jobs).
- **Admin user**: `bin/create_admin` usage and the forced password change.
- **Demo data**: `bin/seed_demo` options, the demo logins, the reset warning.
- **Using the app**: bidding rules (minimum increment, reserve, soft close flag), My Activity, checkout.
- **Payments (stub)**: the magic test card table and what each one does, including how timeouts are settled.
- **Shipping (stub)**: the simulation scenario table, how to pick a scenario, retry and key rules, the reconcile jobs.
- **Back office**: what admins can do, Mission Control at `/admin/jobs`.
- **Admin API**: creating a token, auth header, a short curl example, link to `docs/api.md`.
- **Configuration**: every `config.x.*` setting and env var (§0) with its default.
- **Background jobs**: the job list, queues, and recurring schedule (`config/recurring.yml`).
- **Testing**: `bin/rails test`, `bin/rails test:system`, coverage report location and current threshold, how to run lint and security scans locally (the same checks as CI).

Each phase's checklist (§13) ends with "README updated". A reviewer checks for it before approving the phase.

---

## 12. Test plan (Minitest)

### Coverage
- SimpleCov with **a threshold that rises by phase**: `minimum_coverage` is set to the level reached
  at the end of each phase and is never lowered. Target **90% line coverage by Phase 9**. Phase 1 starts at whatever it reaches.
- **Parallel workers:** in `test_helper.rb`, give each worker its own name
  (`parallelize_setup { |w| SimpleCov.command_name "#{SimpleCov.command_name}-#{w}" }`) and write
  results in `parallelize_teardown`. Coverage is merged before the threshold is checked.
- If `test` and `test:system` run as separate CI jobs, each uploads its `coverage/.resultset.json`
  and a final step merges them with `SimpleCov.collate` and enforces the threshold.

### Model tests
- Validations, CHECK constraints (a DB-level violation raises), string enums and state transitions
  (invalid transitions raise), scopes (`active` honours `ends_at`, `closed`, `ending_soon`, `won_by(user)`),
  `minimum_next_bid_cents`, `reserve_met?`, bidder masking (including 1- and 2-character names).
- Listing editing rules: price fields locked once bids exist, `ends_at` can only move later, starting price syncs `current_price_cents` when there are no bids.

### Service tests
- `Admin::Creator`: create, promote existing, invalid input.
- `Bids::Place`: success, too low, listing closed, **past `ends_at` but still `active`**, admin can't bid,
  already high bidder, denormalized fields updated, **previous high bidder captured correctly for the outbid email**,
  soft close extends `ends_at` and enqueues a new close job (and does nothing when off).
- **Bid concurrency test**: two threads bid at the same time. The test sets
  `self.use_transactional_tests = false`, deletes the rows it created in `teardown`, and needs a test
  DB pool at least as large as the thread count. Exactly one bid wins at a given amount, and `current_price` matches the highest bid.
- `Listings::Close`: sold → order created; no bids → `unsold`; reserve not met → `unsold`, `high_bid`
  kept, no order; **calling it twice creates one order**; an early job after a soft-close extension does nothing.
- `Payments::Charge`:
  - success; decline → `payment_failed` → retry with a different card succeeds (new key);
  - double submit with the same `form_token` → one gateway call;
  - an already paid order → no gateway call;
  - timeout before charge → `payment_pending`, attempt `unknown`, a new submit is refused while pending;
  - **no gateway call happens inside a transaction** (the stub asserts there is no open transaction).
- `Payments::ReconcileJob`: timeout-after-charge → found → `paid` and shipment created (exactly one remote charge);
  timeout-before-charge → not found → `not_charged`/`payment_failed`; reconcile limit → admin alert; an already settled attempt is skipped.
- `Payments::StubGateway` / `Shipping::StubProcessor`: each magic card or scenario; same key + same
  payload → same result; **same key + different payload → `IdempotencyConflictError`**.

### Job tests
- `Shipping::RequestLabelJob`, one test per scenario in §6.3, asserting the final shipment state,
  `attempts_count`, **the outcome on every `shipment_attempts` row** (including `timeout` and
  `transient_error`), the stub's `call_count`, and emails enqueued. The key cases:
  - `timeout_after_commit` → one remote record, tracking number stored, attempts `[timeout, success]`.
  - `flaky:2` → attempts `[transient_error, transient_error, success]`.
  - `timeout` → five `timeout` attempts, then `failed`, admin alerted.
  - `permanent_failure` → a single `permanent_error` attempt, no retry.
  - The job runs twice for an already labelled shipment → no processor call.
  - The concurrency declaration uses an explicit `duration`.
- **Manual retry key rules (§6.5):** retry after retries ran out → same key, the label from the earlier
  lost response is recovered; retry after a permanent failure with an edited address → `key_generation` 2,
  success, two remote records with different keys; using the old key with the new address → `idempotency_conflict`.
- `Shipping::ReconcileJob`: picks only shipments that have been stuck past the cutoff, ignores ones still
  retrying normally, increments `reconcile_count`, marks `failed` at the cap.
- `Listings::CloseJob` / `CloseExpiredJob`.

### Controller / integration tests
- Sign up (role can't be injected), sign in, **forced password change redirects from any page**, a password change ends other sessions.
- **Rate limits** trigger on sign-in, bid (per user, not IP), and payment, using the memory store.
- Public pages are reachable signed out. Everything else redirects to sign in.
- Listings index: pagination, tabs, filters, search with `%` and `_` in the input, drafts hidden, ended-but-active listings not in the Active tab. Show page.
- Bidding through HTTP. Guests are redirected to sign in. Bids on an ended listing are rejected.
- My Activity sections (including unsold shown as "Reserve not met"). Checkout authorization (another user's order → 404).
- Photo upload validation (wrong type, too large, too many).
- Every `/admin` route and `/admin/jobs`: bidder → redirect/403, admin → 200. CRUD happy and sad paths. Refund and manual payment-settle actions.
- API: no token, revoked token, expired token, bidder token → 401/403. Each endpoint returns the right
  shape, pagination, and filters. **Allowlist test**: no response contains `password_digest`,
  `token_digest`, `idempotency_key`, `response`, or `raw`.

### System tests (Capybara + headless Chrome)
- A bidder signs up, browses, bids, and sees the price update. **Two sessions:** the second sees the
  live update, the first sees "You've been outbid" and the second "You're the high bidder" (each banner
  computed for that viewer), and text typed in the second session's bid form survives the broadcast.
- The countdown reaches zero → the bid form is hidden and "Ended, finalizing" is shown.
- The auction closes (time travel), the winner pays with a test card, and sees status `paid`, then `label_created` with tracking.
- Timeout-after-charge card → "Confirming your payment" → after the reconcile job runs, `paid`.
- An admin creates a listing with a photo, publishes it, sees a permanently failed shipment, edits the address, retries, and it succeeds.
- A declined card shows an error, and a retry with a good card succeeds.

### Mailer tests
Each email renders with the correct recipient and links.

### Demo seed script test
One test runs `Seeds::Demo` at a small size (`items: 60, users: 10, images: false`) so the script
keeps working as models change. It checks that:
- it refuses to run in production;
- every listing status, order status and shipment status appears;
- the "exactly one page" category has exactly 24 active items;
- the empty category has none;
- every listing satisfies `current_price_cents == high_bid.amount_cents` (or the starting price when there are no bids);
- every `sold` listing has exactly one order and no `unsold` listing has one;
- running it twice with the same `--seed` creates no duplicate users.

It runs as a non-transactional test with cleanup, or in its own CI step if it's slow.

### CI
- The existing jobs (scan_ruby, scan_js, lint, test) stay.
- **Re-add the system-test job** (removed in commit `970c979`), with Chrome, in the same PR as the
  first system test (Phase 1 sign-up flow). Coverage results are merged as described above.

---

## 13. Implementation phases

Each phase ends with green tests, a working app, the coverage threshold raised to the new level,
and **`README.md` updated** to cover what the phase built: the Features checklist plus any new
commands, config, test cards, scenarios or endpoints (§11.3).

1. **Foundation**: gems, auth generator (+ `allow_unauthenticated_access` setup), sign-up, roles,
   forced password change, session invalidation, rate-limit store, `bin/create_admin`, layout and nav,
   app config initializer, SimpleCov (parallel-safe), first system test + system-test CI job.
2. **Catalog**: categories, listings (admin CRUD, photos with validation, editing rules), public index
   (pagination, tabs, filters, safe search) and detail page, `bin/seed_demo` with users, categories and listings (statuses limited to what exists so far).
3. **Bidding**: `Bids::Place` with locking, bid form, neutral Turbo broadcasts + `bid-status` Stimulus banner, server-anchored countdown, outbid email, soft close (off), rate limits.
4. **Closing**: close job, recurring sweeper, sold/unsold + reserve handling, orders, won/not-won emails, My Activity page.
5. **Payments**: stub gateway (`stub_payment_charges`, magic cards), checkout with address, the
   three-step `Payments::Charge`, `Payments::ReconcileJob` + sweep, receipt and failure emails.
6. **Shipping**: shipments, stub processor and scenarios (including idempotency conflict), `RequestLabelJob`
   with full attempt logging and retry, manual retry with key rotation, stuck-shipment sweeper with cap,
   admin shipment screens, tracking email.
7. **Back office polish**: dashboard, orders (cancel, manual settle, mark refunded), users, Mission Control – Jobs.
8. **Admin API**: tokens, endpoints with field allowlists, docs, tests.
9. **Hardening**: remaining system tests, coverage to 90%, brakeman cleanup, a final README pass to check every section against the running app.

`Seeds::Demo` grows with the app: bids in Phase 3, sold/unsold + orders in Phase 4, payments in
Phase 5, shipments and scenarios in Phase 6. Each of those phases updates the seed script and its test.

---

## 14. Out of scope for v1 (candidates for later)

- Real payment gateway (Stripe) and real shipping provider (EasyPost/Shippo), which fit the existing adapter interfaces.
- **Deployment** (Kamal setup, jobs process / Solid Queue in Puma, production Solid Cable database). Deferred by decision.
- **Tax receipts / donation acknowledgements.** Deferred by decision.
- Refunds through the gateway (v1 only records refunds done outside the app).
- Shipment status webhooks or polling (v1 updates status by hand).
- Weight and size per listing (v1 uses a default parcel from config). International shipping and customs.
- Scheduled listing start times (v1: publishing starts the auction).
- Proxy / max (auto) bidding, Buy It Now, watchlists.
- Offering the item to the second-highest bidder when the winner doesn't pay. Automatic expiry of unpaid orders.
- Rich-text descriptions. Multi-currency, i18n, full-text search (pg_search).
- API write endpoints.

## 15. Decisions (resolved 2026-12-18)

1. **Shipment request:** an admin clicks "Request shipment" by default. A config flag, `auto_request_shipment` (default `false`), lets a paid order request it automatically.
2. **Shipping cost:** a flat rate for every order, set in config (`config.x.shipping.flat_rate_cents`). Domestic only (`allowed_countries`, default `["US"]`).
3. **Admins bidding:** blocked. `Bids::Place` rejects bids from admins, and the item page hides the bid form for them.
4. **Payment deadline:** `payment_due_at` = `closed_at` + 7 days, shown to the winner. It is not enforced in v1.
5. **Anti-sniping soft close:** built, but off by default (`config.x.auctions.soft_close_minutes = nil`).
6. **Reserve price:** an optional, hidden `reserve_price_cents` per listing, with a public "Reserve met / not met" badge. If the reserve isn't met at close, the listing becomes `unsold` (high bid kept, no winner, no order).
7. **Tax receipts and deployment:** out of scope for this plan.

## 16. Changes after plan review (2026-12-18)

- **Winner model:** `winning_bid_id` → `high_bid_id`. New `sold`/`unsold` statuses. Winners come only from orders. Reserve badge added.
- **Live updates:** the broadcast carries only content that is the same for every viewer. The personal banner is computed per viewer in Stimulus. The bid form is never replaced.
- **Payments:** no gateway call inside a transaction (lock → record → commit → call → record). A new key per attempt. New `payment_pending` state. `fetch_charge` + `Payments::ReconcileJob` settle timeouts. Stub detects idempotency conflicts. New timeout-after-charge test card.
- **Shipping:** every outcome is written to `shipment_attempts`. Explicit `limits_concurrency` duration. The key changes only after a permanent failure plus an address edit. Stub detects idempotency conflicts. The sweeper is time-based, with a cutoff longer than the retry window and a cap. Default parcel and domestic-only countries.
- **Listings:** `starts_at` dropped. Ended-but-unclosed listings are handled by `ends_at`. Price fields lock once bids exist. Soft close enqueues a new close job. Cancelling is limited to draft and active listings. Manual refund path for paid orders.
- **Schema:** string enums + CHECK constraints. Email normalized by the auth generator (no citext). Redundant bid index dropped.
- **Security:** `allow_unauthenticated_access`, global forced password change + session invalidation, rate-limit store that works in tests, bid and payment limits keyed by user, escaped search, upload validation, API field allowlists, Mission Control protected through `base_controller_class`, masking for short names.
- **Demo data (added after review):** `bin/seed_demo` / `Seeds::Demo`, 200 items by default across about 10 unevenly sized categories (multi-page, exactly one page, single item, empty), 50 bidders, every order and shipment status, deterministic, refuses production.
- **README (added after review):** replaced in Phase 1 and updated in every phase with what was built. "README updated" is part of each phase's definition of done.
- **Tests/CI:** coverage threshold rises by phase, SimpleCov set up for parallel workers, system-test CI job to be re-added, concurrency test setup spelled out, countdown anchored to the server, tests use fixtures instead of seeds.
- **Implementation (2026-12-18):** all nine phases were built in one change. Where the code differs from or adds to the plan above:
  - **Mailers:** `AuctionMailer` (outbid, won, not_won, listing_cancelled), `PaymentMailer` (receipt, failed),
    `ShipmentMailer` (label_created, delivered) and `AdminMailer` (shipment_failed, payment_unresolved) replace the
    single `OutbidMailer` named in §3.3.
  - **Schema additions:** `shipments.address_updated_at` (compared with `last_attempted_at` to decide key rotation,
    §6.5); `shipments.last_error_kind` also allows `stuck` (set by the sweeper cap, retried with the same key);
    `stub_payment_charges.error_code`; `stub_shipping_records.tracking_number`/`carrier` are nullable because the stub
    records **every** call under its key (needed for `call_count`, `flaky:N`, and for the conflict when an old key is
    reused with an edited address). Orders also have a CHECK that `total_cents = amount_cents + shipping_cents`.
  - **Shipping sweeper** also stamps `last_attempted_at` when it re-enqueues, so the same shipment isn't picked again
    before the next cutoff.
  - **Closed tab** lists sold/unsold listings plus active ones past `ends_at` ("Ended, finalizing").
  - **Adapters:** `Payments::Gateway.current` and `Shipping::Processor.current` also accept an instance in
    `config.x.payment_gateway` / `config.x.shipping_processor` (new, default `:stub`), used by tests to inject failures.
  - **Extra config:** `shipping_stub.slow_ms`, `shipping.retry_attempts`, `shipping.stuck_after`,
    `shipping.reconcile_limit`, `payments.reconcile_limit`, `payments.sweep_after`, plus env vars `APP_TIME_ZONE`,
    `MAILER_FROM` (all in the README's Configuration section).
  - **Databases:** development uses separate Solid Queue and Solid Cable databases (Solid Cable in development so
    broadcasts from `bin/jobs` reach browsers); the test env has a Solid Queue database so Mission Control – Jobs can
    render. Mission Control settings live in `config/application.rb` (the engine reads them before initializers) and
    it always uses the `solid_queue` adapter.
  - **Coverage:** threshold stored in `.coverage_minimum` (98% after this change). `bin/rails coverage:check` merges
    result sets (`RESULTSETS` glob) with `SimpleCov.collate` and enforces it; CI's `coverage` job merges the `test` and
    `system-test` results. `COVERAGE_CHECK=1` makes a plain test run enforce it too.
  - **Admin listings:** drafts can also be deleted.
  - **Demo seed:** at least 50 items; adds a `cancelled` order; Home & Garden is all 24 active items; non-active
    listings go to the smaller categories first so Art & Collectibles keeps 3+ pages; emails, jobs and broadcasts are
    discarded while seeding, and the shared demo password is hashed once (keeps 200 items under 30 s).
  - **API:** rate limit is 300 requests per minute per token.
  - **System tests:** a small workaround in `test/application_system_test_case.rb` for Capybara 3.40's Chrome session
    reset, which current Chrome rejects; and Chrome's password-manager prompts are disabled.
- **High bidder vs. reserve (2026-12-18):** a high bidder whose bid is under the hidden reserve can raise their own
  bid to try to meet it (before, `AlreadyHigh` blocked them, so the auction could only close unsold). Once the
  reserve is met, or when there is no reserve, raising your own bid is still refused (§3.3).
- **Review fixes, RCA-9 (2026-12-18):**
  - **State transitions lock and reload.** `transition_to!` takes a row lock (which re-reads the row) before checking
    the move, so a copy loaded earlier can't overwrite a newer status. Lock order across records:
    order → shipment → payment/shipment attempts. Delivery locks the order first: a refunded order stays refunded
    (the shipment is still recorded as delivered) and only a paid one becomes `fulfilled`.
  - **Interrupted payments recover (§5).** Stale `pending` attempts are swept to `unknown` and reconciled by their
    original key; manual settle accepts them too. Before, nothing ever looked at them and the order stayed
    `payment_pending` for good.
- **Review fixes, RCA-10 (2026-12-18):** refunds and shipping labels are coordinated (§6.4, §7). A refund now also
  cancels a `requested` shipment (new transition `requested → cancelled`); before, only `pending`/`failed` ones were
  cancelled and the queued job still created a label for a refunded order. The refund locks order then shipment and
  checks the shipment's current state. The label job checks the state under the shipment lock before calling, and a
  label that comes back after a refund is kept on the cancelled shipment, flagged on its page, and emailed to admins
  (`AdminMailer#label_after_cancellation`) to void with the carrier.
- **Review fixes, RCA-11 (2026-12-18):** shipping retry and idempotency (§6.2, §6.5, §7).
  - **Address edits only when the key will rotate.** §7 allowed editing on any `failed` shipment, but §6.5 rotates
    the key only after a permanent failure, so an edit after a timeout sent a new address under the old key, got an
    `idempotency_conflict`, and the shipment stayed failed. Editing is now allowed only while `pending` or after a
    permanent failure, under the order and shipment locks.
  - **Stub label issuance is atomic per key.** Two overlapping same-key calls could both see "no label" and issue
    different labels; the stub now locks its record for the check and the issue.
- **Review fixes, RCA-12 (2026-12-18):** monetary limits and close-sweep isolation (§1, §3.3, §4). There was no
  maximum bid and money columns were 32-bit, so a $21.4M bid was accepted, then its order (bid + shipping)
  overflowed and the listing never closed; the sweep stopped at that listing. Now bids and listing prices are capped
  by `auctions.max_bid_cents` (default $1,000,000), money columns are `bigint`, and `CloseExpiredJob` reports and
  skips a listing that fails to close.
- **Review fixes, RCA-13 (2026-12-18):** admin concurrency and listing/shipment rechecks (§4, §6.6, §7). Promote and
  demote moved into `Admin::Roles`, which serializes role changes on the admin rows and rechecks the actor; before,
  two admins could demote each other concurrently and leave no admin. `Listings::Update` checks that the listing is
  still editable under its lock, and `Shipping::ReconcileJob` locks and rechecks each shipment before acting.
- **Review fixes, RCA-14 part 1 (2026-12-18):** the personal banner knew only about live auctions, so after the
  countdown, a close or a cancel the high bidder under a reserve was still told to raise their bid. The panel now
  carries `data-status`, and the banner reports the outcome once bidding is over (§3.3).
- **Review refactor, RCA-14 part 2 (2026-12-18):** `Shipment` keeps its state, single-row transitions and read-only
  rules (`address_editable?`, `rotate_key_for_retry?`, `stuck?`); workflows that lock the order too, send mail or
  enqueue jobs moved to services: `Shipping::Deliver` (was `Shipment#mark_delivered!`, plus the controller's
  delivered email), `Shipping::UpdateAddress` (was `Shipment#update_address!`), and the retry with key rotation in
  `Shipping::Request.retry` (was `Shipment#retry!`). No behaviour change.
- **Review refactor, RCA-14 part 3 (2026-12-18):** the admin dashboard and `GET /api/v1/admin/stats` share one
  `Reports::Stats` object instead of each writing its own queries; `Order.needing_payment_attention` and
  `Shipment.awaiting_label` name the rules that were spelled out inline (`Order#needs_payment_attention?` now uses the
  scope). The API's fields and values are unchanged.
- **RCA-15 (2026-12-18): one payload per idempotency key; conflicts resolved by an admin (§1, §6.4, §6.5).** The
  request was rebuilt on every attempt from the order's address and the current `shipping.default_parcel`, so a
  setting change mid-retry sent a different payload under the same key and the shipment failed with an
  `idempotency_conflict`, recoverable only by re-saving the address. Now `shipments.request_payload` stores the request
  sent under the current key and every retry resends it; it is cleared when the key changes. A conflict still never
  rotates the key automatically (the earlier request may have made a label); the admin gets an explicit "Retry with a
  new key" action (`POST /admin/shipments/:id/retry_with_new_key`) instead of the re-save workaround.
- **GraphQL admin API (2026-12-24):** added `POST /api/v1/graphql` for read-only listing, category, and stats queries.
  It uses the existing admin bearer token authentication and is documented alongside REST in `docs/api.md`.
