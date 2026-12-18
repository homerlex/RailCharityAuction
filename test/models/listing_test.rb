require "test_helper"

class ListingTest < ActiveSupport::TestCase
  test "money attributes accept dollar strings and store cents" do
    listing = Listing.new(starting_price: "12.50", min_increment: "$1,000", reserve_price: "")
    assert_equal 1_250, listing.starting_price_cents
    assert_equal 100_000, listing.min_increment_cents
    assert_nil listing.reserve_price_cents
    assert_equal "12.50", listing.starting_price
    listing.starting_price = "abc"
    assert_equal(-1, listing.starting_price_cents)
  end

  test "validations" do
    listing = Listing.new(starting_price_cents: 0, min_increment_cents: 0, ends_at: 1.day.ago, status: :draft)
    assert_not listing.valid?
    %i[title description category starting_price_cents min_increment_cents ends_at].each do |field|
      assert listing.errors[field].any?, "expected an error on #{field}"
    end
  end

  test "prices can't be more than the maximum bid" do
    max = Listing.max_bid_cents
    listing = Listing.new(starting_price_cents: max + 1, min_increment_cents: max + 1, reserve_price_cents: max + 1)
    assert_not listing.valid?
    %i[starting_price min_increment reserve_price].each do |field|
      assert_includes listing.errors[field], "can't be more than #{Money.format(max)}", field
    end

    listing.assign_attributes(starting_price_cents: max, min_increment_cents: 100, reserve_price_cents: max)
    listing.valid?
    %i[starting_price min_increment reserve_price].each { |field| assert_empty listing.errors[field], field }
  end

  test "reserve must be at least the starting price" do
    listing = create_listing
    listing.reserve_price_cents = 500
    assert_not listing.valid?
    assert listing.errors[:reserve_price_cents].any?
  end

  test "CHECK constraints are enforced by the database" do
    listing = listings(:lamp)
    assert_check_violation { listing.update_column(:starting_price_cents, 0) }
    assert_check_violation { listings(:atlas).update_column(:current_price_cents, 1) }
    assert_check_violation { listings(:atlas).update_column(:status, "closed") }
    assert_check_violation { listings(:atlas).update_column(:reserve_price_cents, 10) }
  end

  test "state transitions are validated" do
    listing = listings(:draft_vase)
    assert_raises(StateMachine::InvalidTransition) { listing.transition_to!(:sold) }
    listing.transition_to!(:active)
    assert_predicate listing, :active?
    listing.transition_to!(:cancelled)
    assert_raises(StateMachine::InvalidTransition) { listing.transition_to!(:active) }
  end

  test "open_for_bidding honours ends_at, not only status" do
    open = Listing.open_for_bidding
    assert_includes open, listings(:lamp)
    assert_not_includes open, listings(:expired_print)
    assert_not_includes open, listings(:draft_vase)
    assert_includes Listing.awaiting_close, listings(:expired_print)
  end

  test "closed, publicly_visible, ending_soon and won_by scopes" do
    order = create_order(winner: users(:bob))
    assert_includes Listing.closed, order.listing
    assert_includes Listing.publicly_visible, order.listing
    assert_not_includes Listing.publicly_visible, listings(:draft_vase)
    assert_not_includes Listing.publicly_visible, listings(:cancelled_clock)
    assert_equal [ order.listing ], Listing.won_by(users(:bob)).to_a
    assert_empty Listing.won_by(users(:alice))

    soon = create_listing(ends_at: 2.hours.from_now)
    assert_includes Listing.ending_soon, soon
    assert_not_includes Listing.ending_soon, listings(:lamp)
  end

  test "minimum next bid is the starting price without bids, then current price plus increment" do
    listing = listings(:lamp)
    assert_equal 1_000, listing.minimum_next_bid_cents
    place_bid(listing, users(:alice), 1_000)
    assert_equal 1_100, listing.reload.minimum_next_bid_cents
  end

  test "reserve_met?" do
    assert listings(:lamp).reserve_met?, "no reserve counts as met"
    atlas = listings(:atlas)
    assert_not atlas.reserve_met?
    place_bid(atlas, users(:alice), 19_000)
    assert_not atlas.reload.reserve_met?
    place_bid(atlas, users(:bob), 20_000)
    assert atlas.reload.reserve_met?
  end

  test "ended?, biddable?, finalizing? and remaining_seconds" do
    lamp = listings(:lamp)
    assert lamp.biddable?
    assert_not lamp.ended?
    assert_in_delta 3.days.to_i, lamp.remaining_seconds, 120
    print = listings(:expired_print)
    assert print.ended?
    assert print.finalizing?
    assert_equal 0, print.remaining_seconds
  end

  test "starting price change syncs current price while there are no bids" do
    listing = listings(:lamp)
    listing.update!(starting_price_cents: 3_000)
    assert_equal 3_000, listing.current_price_cents
  end

  test "price fields are locked and ends_at can only move later once bids exist" do
    listing = listings(:lamp)
    place_bid(listing, users(:alice), 1_200)
    listing.reload

    listing.starting_price_cents = 500
    listing.min_increment_cents = 50
    listing.reserve_price_cents = 5_000
    assert_not listing.valid?
    assert listing.errors[:starting_price].any?
    assert listing.errors[:min_increment].any?
    assert listing.errors[:reserve_price].any?

    listing.reload.ends_at = listing.ends_at - 1.hour
    assert_not listing.valid?
    assert listing.errors[:ends_at].any?

    listing.reload.ends_at = listing.ends_at + 1.day
    listing.title = "New title"
    assert listing.valid?
  end

  test "soft close extends ends_at only when on and inside the window" do
    listing = create_listing(ends_at: 3.minutes.from_now)
    now = Time.current
    listing.extend_for_soft_close!(now)
    assert_not listing.ends_at_changed?, "off by default"

    with_config(:auctions, :soft_close_minutes, 5) do
      listing.extend_for_soft_close!(now)
      assert_in_delta (now + 5.minutes).to_f, listing.ends_at.to_f, 1
    end

    far = create_listing(ends_at: 1.day.from_now)
    with_config(:auctions, :soft_close_minutes, 5) { far.extend_for_soft_close!(now) }
    assert_not far.ends_at_changed?
  end

  test "photo validation: type, size and count" do
    listing = listings(:lamp)
    listing.photos.attach(io: StringIO.new("not an image"), filename: "notes.txt", content_type: "text/plain")
    assert_not listing.valid?
    assert_match(/JPEG, PNG or WebP/, listing.errors[:photos].join)

    listing = listings(:atlas)
    big = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("x"), filename: "big.png", content_type: "image/png")
    big.update_column(:byte_size, 11.megabytes)
    listing.photos.attach(big)
    assert_not listing.valid?
    assert_match(/10 MB/, listing.errors[:photos].join)

    listing = create_listing
    11.times { |i| listing.photos.attach(io: file_fixture("photo.png").open, filename: "p#{i}.png", content_type: "image/png") }
    assert_not listing.valid?
    assert_match(/more than 10/, listing.errors[:photos].join)
  end

  test "winner comes from the order and only when sold" do
    order = create_order(winner: users(:alice))
    assert_equal users(:alice), order.listing.winner
    assert_nil listings(:lamp).winner
  end

  test "sorted falls back to ending soonest" do
    assert_equal Listing.order(ends_at: :asc).order(:id).to_sql, Listing.sorted("bogus").to_sql
  end
end
