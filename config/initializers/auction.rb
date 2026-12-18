# App-level settings. Every setting here is documented in README.md (Configuration).
Rails.application.configure do
  int_env = ->(name, default) { ENV[name].present? ? Integer(ENV[name]) : default }

  config.x.shipping.flat_rate_cents = int_env.("SHIPPING_FLAT_RATE_CENTS", 1_000)
  config.x.shipping.allowed_countries = ENV.fetch("SHIPPING_ALLOWED_COUNTRIES", "US").split(",").map(&:strip)
  config.x.shipping.default_parcel = { weight_grams: 1_000, length_cm: 30, width_cm: 20, height_cm: 10 }
  config.x.shipping.auto_request_shipment = ENV["SHIPPING_AUTO_REQUEST"] == "true"

  # Shipping stub: scenario applied when a shipment has no per-shipment scenario (see Shipping::StubProcessor).
  config.x.shipping_stub.scenario = ENV.fetch("SHIPPING_STUB_SCENARIO", "success")
  config.x.shipping_stub.latency_ms = int_env.("SHIPPING_STUB_LATENCY_MS", 0)
  config.x.shipping_stub.slow_ms = int_env.("SHIPPING_STUB_SLOW_MS", 3_000)

  # nil = soft close (anti-sniping) off. Set to N to extend ends_at to now + N minutes on late bids.
  config.x.auctions.soft_close_minutes = ENV["AUCTIONS_SOFT_CLOSE_MINUTES"].presence&.then { Integer(it) }
  config.x.auctions.payment_window_days = int_env.("AUCTIONS_PAYMENT_WINDOW_DAYS", 7)
  # Highest bid accepted, and the cap on a listing's starting price, reserve and increment
  # (default $1,000,000). Stops a typo or troll bid from winning an auction.
  config.x.auctions.max_bid_cents = int_env.("AUCTIONS_MAX_BID_CENTS", 100_000_000)

  config.x.payment_gateway = :stub
  config.x.shipping_processor = :stub

  # Payment reconcile: tries before an unknown payment is flagged for an admin, and how old an
  # unknown attempt must be before the recurring sweep picks it up.
  config.x.payments.reconcile_limit = 5
  config.x.payments.sweep_after = 15.minutes

  # Shipping retry/reconcile tuning.
  config.x.shipping.retry_attempts = 5
  config.x.shipping.stuck_after = 30.minutes
  config.x.shipping.reconcile_limit = 3

  # Rate limits need a real store. The test env cache is :null_store, so tests get a memory store.
  # Rails.cache is already set up when initializers run.
  config.x.rate_limit_store = Rails.env.test? ? ActiveSupport::Cache::MemoryStore.new : Rails.cache
end
