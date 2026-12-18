# Small factory-style helpers for states that are awkward as fixtures. Tests never use demo seed data.
module FactoryHelper
  ADDRESS = {
    ship_name: "Alice Bidder", ship_line1: "1 Main St", ship_line2: "", ship_city: "Springfield",
    ship_region: "IL", ship_postal_code: "62701", ship_country: "US"
  }.freeze

  # Runs the block in a savepoint (so the test transaction survives) and expects a DB CHECK violation.
  def assert_check_violation(&block)
    assert_raises(ActiveRecord::CheckViolation) { ActiveRecord::Base.transaction(requires_new: true, &block) }
  end

  def assert_unique_violation(&block)
    assert_raises(ActiveRecord::RecordNotUnique) { ActiveRecord::Base.transaction(requires_new: true, &block) }
  end

  # Temporarily sets a config.x value, e.g. with_config(:auctions, :soft_close_minutes, 5) { ... }
  def with_config(namespace, key, value)
    options = Rails.configuration.x.public_send(namespace)
    previous = options[key]
    options[key] = value
    yield
  ensure
    options[key] = previous
  end

  def create_user(name: "Test User #{SecureRandom.hex(3)}", role: :bidder, **attrs)
    User.create!(name: name, email_address: "#{SecureRandom.hex(6)}@example.com", password: "password123",
                 role: role, **attrs)
  end

  def create_category(name: "Category #{SecureRandom.hex(3)}")
    Category.create!(name: name)
  end

  # An active (published) listing by default.
  def create_listing(status: :active, ends_at: 1.day.from_now, starting_price_cents: 1_000, min_increment_cents: 100,
                     reserve_price_cents: nil, category: categories(:art), **attrs)
    Listing.create!(title: attrs.delete(:title) || "Item #{SecureRandom.hex(3)}", description: "A lovely item.",
                    category: category, created_by: users(:admin), starting_price_cents: starting_price_cents,
                    min_increment_cents: min_increment_cents, reserve_price_cents: reserve_price_cents,
                    ends_at: ends_at, status: status, published_at: (status.to_s == "active" ? Time.current : nil), **attrs)
  end

  def place_bid(listing, user, amount_cents)
    Bids::Place.call(listing: listing, user: user, amount_cents: amount_cents)
  end

  # A listing that closed as sold to `winner`, with its order.
  def create_order(winner: users(:alice), amount_cents: 2_500, **listing_attrs)
    listing = create_listing(**listing_attrs)
    place_bid(listing, winner, amount_cents)
    travel_to(listing.ends_at + 1.second) { Listings::Close.call(listing) }
    listing.reload.order
  end

  def pay_order(order, card: "4242424242424242", address: ADDRESS)
    Payments::Charge.call(order: order, source_token: card, form_token: SecureRandom.uuid, address: address)
  end

  def create_paid_order(**attrs)
    order = create_order(**attrs)
    pay_order(order)
    order.reload
  end

  def create_requested_shipment(scenario: nil)
    shipment = create_paid_order.shipment
    shipment.update!(simulate_scenario: scenario)
    shipment.request!
    shipment
  end
end
