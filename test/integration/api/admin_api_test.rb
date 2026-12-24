require "test_helper"

class AdminApiTest < ActionDispatch::IntegrationTest
  FORBIDDEN_KEYS = %w[password_digest token_digest idempotency_key form_token source_fingerprint response raw].freeze

  setup do
    @token = ApiToken.issue!(user: users(:admin), name: "test")
    @order = create_paid_order(winner: users(:alice), title: "API Painting")
    Shipping::Request.call(@order.shipment)
  end

  def api_get(path, token: @token.plain_token, **params)
    get path, params: params, headers: (token ? { "Authorization" => "Bearer #{token}" } : {})
    response.parsed_body
  end

  def keys_in(value)
    case value
    when Hash then value.keys + value.values.flat_map { keys_in(it) }
    when Array then value.flat_map { keys_in(it) }
    else []
    end
  end

  test "no token, bad token, revoked token and expired token are 401" do
    api_get "/api/v1/admin/listings", token: nil
    assert_response :unauthorized
    assert_equal "unauthorized", response.parsed_body.dig("error", "code")
    api_get "/api/v1/admin/listings", token: "rca_nope"
    assert_response :unauthorized

    revoked = ApiToken.issue!(user: users(:admin), name: "old")
    revoked.revoke!
    api_get "/api/v1/admin/listings", token: revoked.plain_token
    assert_response :unauthorized

    expired = ApiToken.issue!(user: users(:admin), name: "exp", expires_at: 1.minute.from_now)
    travel 2.minutes do
      api_get "/api/v1/admin/listings", token: expired.plain_token
      assert_response :unauthorized
    end
  end

  test "a bidder's token is 403" do
    bidder_token = ApiToken.issue!(user: users(:alice), name: "sneaky")
    api_get "/api/v1/admin/listings", token: bidder_token.plain_token
    assert_response :forbidden
    assert_equal "forbidden", response.parsed_body.dig("error", "code")
  end

  test "updates last_used_at" do
    api_get "/api/v1/admin/stats"
    assert @token.reload.last_used_at
  end

  test "GraphQL endpoint shares admin token authentication and exposes allowlisted queries" do
    post "/api/v1/graphql", params: { query: '{ listings(status: "sold") { id title currentPriceCents currentPrice reserveMet category { name } } stats { raisedCents raised } }' },
         headers: { "Authorization" => "Bearer #{@token.plain_token}" }
    assert_response :success, response.body
    assert response.parsed_body.key?("data"), response.body
    body = response.parsed_body.fetch("data")
    assert_equal "API Painting", body.fetch("listings").sole.fetch("title")
    assert_equal "$25.00", body.fetch("listings").sole.fetch("currentPrice")
    assert body.fetch("listings").sole.fetch("reserveMet")
    assert body.fetch("stats").key?("raisedCents")

    post "/api/v1/graphql", params: { query: "{ categories { id name } }" }
    assert_response :unauthorized
  end

  test "GraphQL rejects queries above the schema complexity limit" do
    aliases = (1..10).map { |index| "listing_set_#{index}: listings { id }" }.join(" ")
    post "/api/v1/graphql", params: { query: "{ #{aliases} }" },
         headers: { "Authorization" => "Bearer #{@token.plain_token}" }

    assert_response :success
    assert_match(/complexity/i, response.parsed_body.fetch("errors").first.fetch("message"))
  end

  test "listings: shape, money, winner from the order, filters, pagination" do
    body = api_get "/api/v1/admin/listings", status: "sold"
    assert_response :success
    listing = body["data"].sole
    assert_equal "API Painting", listing["title"]
    assert_equal 2_500, listing["current_price_cents"]
    assert_equal "$25.00", listing["current_price"]
    assert_equal users(:alice).id, listing.dig("winner", "id")
    assert listing["reserve_met"]
    assert_match(/Z\z/, listing["ends_at"])
    assert_equal({ "page" => 1, "per_page" => 25, "total" => 1, "next" => nil }, body["meta"])

    body = api_get "/api/v1/admin/listings/#{listings(:lamp).id}"
    assert_nil body.dig("data", "winner")
    assert_nil body.dig("data", "high_bid")

    body = api_get "/api/v1/admin/listings", category_id: categories(:books).id
    assert_equal [ "Rare Atlas of 1890" ], body["data"].map { it["title"] }
    body = api_get "/api/v1/admin/listings", ends_before: 4.days.from_now.utc.iso8601, ends_after: 1.hour.from_now.utc.iso8601
    assert_includes body["data"].map { it["title"] }, "Brass Table Lamp"
    assert_not_includes body["data"].map { it["title"] }, "Rare Atlas of 1890"

    api_get "/api/v1/admin/listings", ends_before: "yesterday"
    assert_response :unprocessable_entity

    body = api_get "/api/v1/admin/listings", per_page: 2
    assert_equal 2, body["data"].size
    assert_equal 2, body.dig("meta", "next")
    assert_match(/rel="next"/, response.headers["Link"])
  end

  test "listing bids are unmasked" do
    place_bid(listings(:lamp), users(:bob), 1_000)
    body = api_get "/api/v1/admin/listings/#{listings(:lamp).id}/bids"
    assert_equal "Bob Bidder", body["data"].sole.dig("bidder", "name")
  end

  test "categories, users, bids" do
    assert_equal 3, api_get("/api/v1/admin/categories")["data"].size
    assert_equal [ users(:alice).id ], api_get("/api/v1/admin/users", q: "alice")["data"].map { it["id"] }
    assert api_get("/api/v1/admin/users", role: "admin")["data"].all? { it["role"] == "admin" }
    assert_equal 1, api_get("/api/v1/admin/users/#{users(:alice).id}").dig("data", "orders_count")
    assert_equal [ users(:alice).id ], api_get("/api/v1/admin/bids", user_id: users(:alice).id)["data"].map { it.dig("bidder", "id") }.uniq
    assert_equal 1, api_get("/api/v1/admin/bids", listing_id: @order.listing_id)["data"].size
  end

  test "orders and shipments include attempts and addresses" do
    body = api_get "/api/v1/admin/orders/#{@order.id}"
    data = body["data"]
    assert_equal "paid", data["status"]
    assert_equal "Springfield", data.dig("shipping_address", "city")
    attempt = data["payment_attempts"].sole
    assert_equal "succeeded", attempt["status"]
    assert_equal @order.total_cents, attempt["amount_cents"]

    assert_equal 1, api_get("/api/v1/admin/orders", status: "paid")["data"].size
    assert_empty api_get("/api/v1/admin/orders", status: "refunded")["data"]

    perform_enqueued_jobs(only: Shipping::RequestLabelJob)
    body = api_get "/api/v1/admin/shipments/#{@order.shipment.id}"
    assert_equal "label_created", body.dig("data", "status")
    assert_equal "success", body.dig("data", "attempts").sole["outcome"]
    assert_equal 1, api_get("/api/v1/admin/shipments", status: "label_created")["data"].size
  end

  test "stats" do
    body = api_get "/api/v1/admin/stats"
    assert_equal @order.total_cents, body.dig("data", "raised_cents")
    assert_equal 1, body.dig("data", "pending_shipments")
  end

  test "404 uses the error shape" do
    api_get "/api/v1/admin/orders/999999"
    assert_response :not_found
    assert_equal "not_found", response.parsed_body.dig("error", "code")
  end

  test "allowlist: no response contains digests, keys, tokens or raw responses" do
    perform_enqueued_jobs(only: Shipping::RequestLabelJob)
    paths = %w[/api/v1/admin/listings /api/v1/admin/categories /api/v1/admin/users /api/v1/admin/bids /api/v1/admin/orders
               /api/v1/admin/shipments /api/v1/admin/stats] +
            [ "/api/v1/admin/listings/#{@order.listing_id}", "/api/v1/admin/listings/#{@order.listing_id}/bids",
              "/api/v1/admin/users/#{users(:alice).id}", "/api/v1/admin/orders/#{@order.id}",
              "/api/v1/admin/shipments/#{@order.shipment.id}" ]
    paths.each do |path|
      body = api_get(path)
      assert_response :success
      leaked = keys_in(body) & FORBIDDEN_KEYS
      assert_empty leaked, "#{path} leaked #{leaked}"
      assert_not_includes response.body, @order.payment_attempts.first.idempotency_key
      assert_not_includes response.body, @order.shipment.idempotency_key
    end
  end

  test "rate limited per token" do
    with_rate_limit_hits(300) { api_get "/api/v1/admin/stats" }
    api_get "/api/v1/admin/stats"
    assert_response :too_many_requests
    other = ApiToken.issue!(user: users(:admin), name: "other")
    api_get "/api/v1/admin/stats", token: other.plain_token
    assert_response :success
  end

  private
    def with_rate_limit_hits(n)
      n.times { yield }
    end
end
