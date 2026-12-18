# AGENTS.md

Guidance for AI coding agents (and humans) working in this repo.

## Project
RailCharityAuction is an eBay-style charity auction site. Admins manage listings, bidders sign up
and bid, winners pay through a stubbed gateway, and admins fulfil orders through an async, stubbed
shipping processor. There is also a read-only admin JSON API.

**The plan is the source of truth:** [plans/initial_offering/plan.md](plans/initial_offering/plan.md).
Read the relevant section before you build a feature. If the code has to differ from the plan, update
the plan in the same change and add a line to its §16 change log. Don't silently diverge from it.

Stack: Rails 8.1, Ruby 3.4 (`.ruby-version`), PostgreSQL, Hotwire (Turbo + Stimulus, importmap,
no Node build), Solid Queue / Cache / Cable, Minitest + Capybara, jbuilder, Propshaft.

## Commands
| Task | Command |
|---|---|
| Setup | `bin/setup` |
| Run app (web + jobs) | `bin/dev` |
| Unit/integration tests | `bin/rails test` (single file: `bin/rails test test/models/bid_test.rb:42`) |
| System tests | `bin/rails test:system` |
| Coverage gate | `bin/rails coverage:check` (after the tests; threshold in `.coverage_minimum`) |
| Lint | `bin/rubocop` (autofix: `bin/rubocop -a`) |
| Security | `bin/brakeman --no-pager`, `bin/bundler-audit`, `bin/importmap audit` |
| Everything CI runs locally | `bin/ci` (see `config/ci.rb`) |
| Create admin | `bin/create_admin --name "Jane Doe" --email jane@example.org` |
| Demo data | `bin/seed_demo [--items 200 --users 50 --reset --seed N --no-images]` |

Local Postgres settings come from env vars (`POSTGRES_HOST/PORT/USER/PASSWORD`, see
`config/database.yml`), usually through `.env`. `.env` is gitignored: never commit it or print its contents.

## Definition of done (every change)
1. Tests are added or updated, and `bin/rails test` passes (plus `bin/rails test:system` if you touched UI flows).
2. `bin/rubocop` and `bin/brakeman` are clean. Don't add rubocop disables or brakeman ignores without a comment saying why.
3. Coverage doesn't fall below the current SimpleCov `minimum_coverage`. Raise the threshold at the end of each plan phase and never lower it.
4. **`README.md` is updated in the same change** for any user- or developer-visible feature:
   the Features checklist plus any new commands, config/env vars, test cards, shipping scenarios,
   jobs, or API endpoints (plan §11.3). Document only what exists. Planned work stays in the plan.
5. `Seeds::Demo` / `bin/seed_demo` is updated if the change adds models or statuses the demo data should cover, and its test still passes.
6. `docs/api.md` is updated for any API change.

## Architecture conventions
- **Business logic lives in service objects** under `app/services/<domain>/` (e.g. `Bids::Place`,
  `Listings::Close`, `Payments::Charge`, `Shipping::MarkFailed`). Controllers and jobs stay thin and call services.
- **Money is integer cents** (`*_cents` columns, `bigint`). Never use floats or decimals for money. Format with the `Money` helper.
- **Enums are string-backed** and backed by a DB `CHECK` constraint. Put state changes in model
  methods that raise on an invalid transition. Don't call `update(status: ...)` directly.
- **Rules go in the database as well as the model:** NOT NULL, foreign keys, unique indexes, and CHECK constraints in every migration.
- **Times are stored in UTC.** "Has this ended?" checks use `ends_at`, not only `status` (a listing can be past `ends_at` before the close job runs).
- **Concurrency:** anything that reads then writes contested state (bids, closing, payment, shipment
  results) uses `with_lock`. Capture any "previous" value you need (e.g. the previous high bidder) inside the lock.
  `transition_to!` locks and reloads the row itself, so save other changes first or pass them as attributes.
  When a change spans records, lock in this order: order → shipment → payment/shipment attempts.
- **Never make an external or gateway call inside a DB transaction or lock.** Pattern:
  lock → check state → record a pending attempt → commit → call out → lock → record the result.
- **Idempotency is required** for jobs and external calls. Jobs must be safe to run twice (guard on
  state first). External calls carry an idempotency key, following the plan's rules on when it changes
  (§5 for payments, §6.5 for shipping). Every external call writes an attempt row (`payment_attempts`, `shipment_attempts`) with its outcome.
- **Jobs** run on Solid Queue. Use `retry_on` for errors worth retrying and finish failures that won't
  succeed on retry inside `perform`. Set an explicit `duration:` on `limits_concurrency`. Recurring jobs go in `config/recurring.yml`.
- **Stubs:** `Payments::StubGateway` and `Shipping::StubProcessor` sit behind adapter interfaces and
  keep their "remote" state in `stub_*` tables. Keep the magic cards and scenarios in the README matching the code.
- **Live updates:** Turbo broadcasts carry only content that looks the same to every viewer. Per-user state is computed in Stimulus. Never replace a form the user may be typing in.
- **Config** goes under `config.x.*` in `config/initializers/auction.rb`. Any new setting must also be listed in the README's Configuration section.

## Security rules
- Authentication is required by default. Public actions opt out with `allow_unauthenticated_access`.
- Admin areas inherit from `Admin::BaseController` (`require_admin`). That includes Mission Control (`base_controller_class`).
- Scope records to the current user: `Current.user.orders.find(id)`, never `Order.find(params[:id])` in bidder-facing code.
- `role` is never permitted in bidder-facing strong params.
- `rate_limit` uses `store: Rails.configuration.x.rate_limit_store`. Key bid and payment limits by user id.
- Escape LIKE input with `sanitize_sql_like`. Render user text with `simple_format`/escaping, never `html_safe`/`raw`.
- API responses use explicit jbuilder field allowlists. Never output digests, tokens, idempotency keys, or raw gateway/processor responses.
- Never store real card data. Never commit secrets (`.env`, `config/master.key`, credentials).

## Testing conventions
- Minitest with fixtures in `test/fixtures` and helpers in `test/test_helpers/`. **Tests never depend on demo seed data.**
- Tests run in parallel. Don't depend on test order or on global state.
- Freeze or move time with `travel_to` for anything involving `ends_at`, deadlines, or reconcile cutoffs.
- Jobs: use `perform_enqueued_jobs` and assert final state, `attempts_count`, and the attempt rows' outcomes.
  Cover each stub scenario or magic card the code supports.
- Concurrency tests set `self.use_transactional_tests = false` and clean up in `teardown`.
- System tests need headless Chrome. Add one for any new user-facing flow.

## Gotchas
- `bin/ci` runs `db:seed:replant` in the **test** env, so `db/seeds.rb` must succeed there (only call `Seeds::Demo` in development). `bin/seed_demo` refuses to run in production.
- The test env cache store is `:null_store`. Rate limits only work in tests because of the dedicated memory store.
- GitHub CI runs `test` and `system-test` as separate jobs and a final `coverage` job that merges both result sets
  (`bin/rails coverage:check`) against `.coverage_minimum`. Raise that file at the end of each phase; never lower it.
- Mission Control – Jobs settings must stay in `config/application.rb` (the engine reads them before initializers run).
- Inside the Mission Control engine, use `main_app.` route helpers in shared controller code (e.g. auth redirects).

## Git
- Commit messages: `RCA-<n> - <Imperative summary>` (e.g. `RCA-4 - Add bid placement service`).
- Only commit or push when asked. Keep each commit focused on one change, with tests and README/doc updates in it.
