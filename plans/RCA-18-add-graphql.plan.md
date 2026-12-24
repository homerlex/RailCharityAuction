# RCA-18 - Add a read-only GraphQL API

## Status

Backfilled after implementation. The endpoint is available at `POST /api/v1/graphql`.

## Goal

Provide an authenticated GraphQL entry point for admin read queries while keeping the existing REST API
available. Place both API styles under `/api/v1` so the version boundary is clear and consistent.

## Scope

- Use the `graphql` gem and expose a JSON GraphQL endpoint at `/api/v1/graphql`.
- Reuse the existing admin API bearer-token authentication, token usage timestamp, and per-token rate limit.
- Provide read-only query fields for listings, an individual listing, categories, and aggregate stats.
- Keep returned fields explicitly allowlisted and cap listing results at 100 records.
- Bound query work with schema complexity and depth limits; account for the 100-row listings cap in field complexity.
- Document authentication and query examples in `docs/api.md` and the README.
- Cover the endpoint's successful query and missing-token behavior in API integration tests.

## Acceptance criteria

- An active API token belonging to a current admin can execute GraphQL queries at `POST /api/v1/graphql`.
- Missing, invalid, expired, revoked, or non-admin tokens follow the existing API authentication behavior.
- The schema exposes no write operations or sensitive token, payment, or shipping payload fields.
- Queries over complexity 500 or depth 15 are rejected before resolver execution.
- Docs and tests use the versioned URL.
- The existing REST endpoints remain available at `/api/v1/admin`.

## Implementation record

- Added schema types and resolvers for listings, categories, and stats, plus lookup of one listing.
- Mounted the GraphQL controller at `/api/v1/graphql` with the existing admin API base controller.
- Updated README and API documentation with request examples and schema details.
- Added integration coverage for a successful query and unauthenticated access.
- Moved the initial implementation from `/api/graphql` to `/api/v1/graphql` for version consistency.
- Limited schema complexity to 500 and depth to 15; each `listings` selection costs at least 100 complexity points.
- Added integration coverage proving aliased listing selections over the complexity limit are rejected.
