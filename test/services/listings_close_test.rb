require "test_helper"

class ListingsCloseTest < ActiveSupport::TestCase
  test "sold: creates the order with flat shipping and a payment due date" do
    listing = create_listing
    place_bid(listing, users(:alice), 1_000)
    place_bid(listing, users(:bob), 1_500)
    travel_to(listing.ends_at + 1.second) do
      assert_enqueued_email_with(AuctionMailer, :not_won, args: [ users(:alice), listing ]) do
        Listings::Close.call(listing)
      end
    end
    listing.reload
    assert_predicate listing, :sold?
    order = listing.order
    assert_equal users(:bob), order.user
    assert_equal 1_500, order.amount_cents
    assert_equal Rails.configuration.x.shipping.flat_rate_cents, order.shipping_cents
    assert_equal listing.closed_at + 7.days, order.payment_due_at
    assert_predicate order, :awaiting_payment?
    assert_enqueued_email_with AuctionMailer, :won, args: [ order ]
  end

  test "no bids: unsold, no order" do
    listing = create_listing
    travel_to(listing.ends_at + 1.second) { Listings::Close.call(listing) }
    assert_predicate listing.reload, :unsold?
    assert_nil listing.order
    assert listing.closed_at
  end

  test "reserve not met: unsold, high bid kept, no order, not-won email to the high bidder" do
    listing = create_listing(reserve_price_cents: 5_000)
    bid = place_bid(listing, users(:alice), 1_000)
    travel_to(listing.ends_at + 1.second) do
      assert_enqueued_email_with(AuctionMailer, :not_won, args: [ users(:alice), listing ]) { Listings::Close.call(listing) }
    end
    listing.reload
    assert_predicate listing, :unsold?
    assert_equal bid, listing.high_bid
    assert_nil listing.order
    assert_nil listing.winner
  end

  test "reserve met exactly: sold" do
    listing = create_listing(reserve_price_cents: 2_000)
    place_bid(listing, users(:alice), 2_000)
    travel_to(listing.ends_at + 1.second) { Listings::Close.call(listing) }
    assert_predicate listing.reload, :sold?
  end

  test "calling it twice creates one order" do
    listing = create_listing
    place_bid(listing, users(:alice), 1_000)
    travel_to(listing.ends_at + 1.second) do
      Listings::Close.call(listing)
      assert_no_difference("Order.count") { Listings::Close.call(listing.id) }
    end
  end

  test "an early job (e.g. after a soft-close extension) does nothing" do
    listing = create_listing
    Listings::Close.call(listing)
    assert_predicate listing.reload, :active?
    assert_nil listing.closed_at
  end

  test "drafts and cancelled listings are left alone" do
    travel 30.days do
      Listings::Close.call(listings(:draft_vase))
      Listings::Close.call(listings(:cancelled_clock))
    end
    assert_predicate listings(:draft_vase).reload, :draft?
    assert_predicate listings(:cancelled_clock).reload, :cancelled?
  end
end
