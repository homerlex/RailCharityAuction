# Admin API (v1, read-only)

REST base path: `/api/v1/admin`; its endpoints are `GET`. The GraphQL endpoint is `POST /api/v1/graphql`.

## GraphQL

The GraphQL endpoint is `POST /api/v1/graphql`. It uses the same admin bearer token authentication,
rate limit, and token `last_used_at` update as the REST API. Requests use the usual JSON envelope:

```bash
curl -X POST http://localhost:3000/api/v1/graphql \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  --data '{"query":"{ listings { id title status currentPriceCents currentPrice reserveMet category { id name } } stats { raisedCents raised activeListings pendingPayments pendingShipments failedShipments } }"}'
```

The read-only query fields currently available are `listings(status:, categoryId:)`, `listing(id:)`,
`categories`, and `stats`. A list returns at most 100 records, ordered by id. Listing fields are
explicitly defined in the schema; they do not include bidder identities, addresses, tokens, or raw
gateway data. GraphQL validation errors use the standard GraphQL `errors` array; authentication and
rate-limit failures retain the REST API's `{ "error": { "code": "...", "message": "..." } }` shape.
Queries are limited to a complexity score of 500 and a depth of 15. Each `listings` selection costs at
least 100 complexity points because one resolver can return up to 100 rows. Requests over either limit
are rejected during query validation before resolvers run.

Example using variables:

```json
{
  "query": "query Listings($status: String!) { listings(status: $status) { id title currentPrice } }",
  "variables": { "status": "active" }
}
```

## Authentication

Create a token in the back office (**API tokens → New token**). The plain token is shown once; only a
SHA-256 digest is stored. Send it as a bearer token:

```bash
export TOKEN=rca_...
curl -H "Authorization: Bearer $TOKEN" http://localhost:3000/api/v1/admin/stats
```

A request is accepted only if the token exists, is not revoked, has not expired, and belongs to a user who is
**currently an admin**. Each accepted request updates the token's `last_used_at`.

| Status | `error.code` | When |
|---|---|---|
| 401 | `unauthorized` | Missing, unknown, revoked or expired token |
| 403 | `forbidden` | The token's owner is not an admin |
| 404 | `not_found` | No record with that id |
| 422 | `invalid_parameter` | A bad parameter, such as a time that isn't ISO 8601 |
| 429 | `rate_limited` | More than 300 requests per minute with one token |

Errors always look like:

```json
{ "error": { "code": "not_found", "message": "Not found" } }
```

## Conventions

- **Pagination:** `page` (default 1) and `per_page` (default 25, max 100). List responses carry
  `meta: { page, per_page, total, next }` (`next` is `null` on the last page) and a `Link` header with
  `first`, `prev`, `next` and `last` URLs.
- **Money** appears twice: integer cents and a formatted string, e.g. `"current_price_cents": 2500, "current_price": "$25.00"`.
- **Timestamps** are ISO 8601 in UTC, e.g. `"2026-12-18T17:00:00Z"`.
- **Field allowlists:** every resource lists its fields explicitly. Password and token digests, idempotency
  keys, form tokens, card fingerprints and raw gateway/processor responses are never returned. Shipping
  addresses appear only on orders and shipments.

## Endpoints

### `GET /listings`

Filters: `status` (`draft|active|sold|unsold|cancelled`), `category_id`, `ends_before`, `ends_after` (ISO 8601).

```bash
curl -H "Authorization: Bearer $TOKEN" "http://localhost:3000/api/v1/admin/listings?status=sold&per_page=2"
```

```json
{
  "data": [
    {
      "id": 12, "title": "Signed Jersey", "description": "…", "status": "sold",
      "category": { "id": 3, "name": "Sports Memorabilia" },
      "starting_price_cents": 5000, "starting_price": "$50.00",
      "min_increment_cents": 500, "min_increment": "$5.00",
      "reserve_price_cents": null, "reserve_price": null,
      "current_price_cents": 8500, "current_price": "$85.00",
      "bids_count": 6, "reserve_met": true,
      "high_bid": { "id": 77, "amount_cents": 8500, "amount": "$85.00", "user_id": 9, "user_name": "Jane Doe" },
      "winner": { "id": 9, "name": "Jane Doe", "email_address": "jane@example.org", "order_id": 4 },
      "ends_at": "2026-12-10T17:00:00Z", "published_at": "2026-12-03T17:00:00Z",
      "closed_at": "2026-12-10T17:00:31Z", "created_at": "2026-12-02T15:12:00Z"
    }
  ],
  "meta": { "page": 1, "per_page": 2, "total": 20, "next": 2 }
}
```

`high_bid` is simply the highest bid. `winner` comes from the order and is `null` unless the listing is
`sold`. An `unsold` listing can have a `high_bid` but no `winner` (reserve not met).

### `GET /listings/:id`

One listing, same fields, wrapped in `data`.

### `GET /listings/:id/bids`

Bids on a listing, highest first, with the bidder's full name and email (not masked):

```json
{ "data": [ { "id": 77, "listing_id": 12, "amount_cents": 8500, "amount": "$85.00",
              "bidder": { "id": 9, "name": "Jane Doe", "email_address": "jane@example.org" },
              "created_at": "2026-12-09T20:01:00Z" } ],
  "meta": { "page": 1, "per_page": 25, "total": 6, "next": null } }
```

### `GET /bids`

All bids, newest first. Filters: `user_id`, `listing_id`. Same fields as above.

### `GET /categories`

`id`, `name`, `slug`, `description`, `position`.

### `GET /users`, `GET /users/:id`

Filters: `role` (`bidder|admin`), `q` (matches name or email). Fields: `id`, `name`, `email_address`, `role`,
`must_change_password`, `created_at`. The single-user response adds `bids_count` and `orders_count`.

### `GET /orders`, `GET /orders/:id`

Filter: `status` (`awaiting_payment|payment_pending|payment_failed|paid|fulfilled|cancelled|refunded`).

```json
{
  "data": {
    "id": 4, "listing_id": 12, "status": "paid",
    "user": { "id": 9, "name": "Jane Doe", "email_address": "jane@example.org" },
    "amount_cents": 8500, "amount": "$85.00", "shipping_cents": 1000, "shipping": "$10.00",
    "total_cents": 9500, "total": "$95.00",
    "shipping_address": { "name": "Jane Doe", "line1": "1 Main St", "line2": null, "city": "Springfield",
                          "region": "IL", "postal_code": "62701", "country": "US" },
    "payment_reference": "ch_stub_1a2b3c4d5e6f7a8b", "paid_at": "2026-12-10T18:00:00Z",
    "payment_due_at": "2026-12-17T17:00:31Z", "refunded_at": null, "refund_note": null,
    "payment_attempts": [
      { "id": 5, "status": "declined", "amount_cents": 9500, "amount": "$95.00", "error_code": "card_declined",
        "created_at": "2026-12-10T17:58:00Z", "updated_at": "2026-12-10T17:58:01Z" },
      { "id": 6, "status": "succeeded", "amount_cents": 9500, "amount": "$95.00", "error_code": null,
        "created_at": "2026-12-10T18:00:00Z", "updated_at": "2026-12-10T18:00:01Z" }
    ],
    "created_at": "2026-12-10T17:00:31Z"
  }
}
```

### `GET /shipments`, `GET /shipments/:id`

Filter: `status` (`pending|requested|label_created|in_transit|delivered|failed|cancelled`).

```json
{
  "data": {
    "id": 3, "order_id": 4, "status": "label_created", "carrier": "UPS", "tracking_number": "STUB8KQ2M1XW0ZP4TA",
    "attempts_count": 2, "reconcile_count": 0, "last_error": null, "last_error_kind": null,
    "shipping_address": { "name": "Jane Doe", "line1": "1 Main St", "line2": null, "city": "Springfield",
                          "region": "IL", "postal_code": "62701", "country": "US" },
    "requested_at": "2026-12-11T10:00:00Z", "last_attempted_at": "2026-12-11T10:00:04Z",
    "shipped_at": null, "delivered_at": null,
    "attempts": [
      { "attempt_number": 1, "outcome": "timeout", "duration_ms": 30012, "error_message": "shipping provider timed out",
        "created_at": "2026-12-11T10:00:00Z", "updated_at": "2026-12-11T10:00:30Z" },
      { "attempt_number": 2, "outcome": "success", "duration_ms": 120, "error_message": null,
        "created_at": "2026-12-11T10:00:34Z", "updated_at": "2026-12-11T10:00:34Z" }
    ],
    "created_at": "2026-12-10T18:00:01Z"
  }
}
```

Attempt `outcome` is one of `success`, `duplicate`, `timeout`, `transient_error`, `permanent_error`,
`idempotency_conflict`, or `null` while a call is in progress.

### `GET /stats`

```json
{ "data": { "raised_cents": 1250000, "raised": "$12,500.00", "active_listings": 140,
            "pending_payments": 6, "pending_shipments": 5, "failed_shipments": 2 } }
```

`raised` counts paid and fulfilled orders (refunded orders are excluded). `pending_payments` counts orders
awaiting payment, pending confirmation or failed; `pending_shipments` counts shipments `pending` or `requested`.
