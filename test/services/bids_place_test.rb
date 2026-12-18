require "test_helper"

class BidsPlaceTest < ActiveSupport::TestCase
  setup { @listing = listings(:lamp) }

  test "places a bid and updates the denormalized fields" do
    bid = place_bid(@listing, users(:alice), 1_000)
    @listing.reload
    assert_equal bid, @listing.high_bid
    assert_equal 1_000, @listing.current_price_cents
    assert_equal 1, @listing.bids_count
  end

  test "rejects bids below the minimum" do
    error = assert_raises(Bids::Place::TooLow) { place_bid(@listing, users(:alice), 999) }
    assert_match "$10.00", error.message
    place_bid(@listing, users(:alice), 1_000)
    assert_raises(Bids::Place::TooLow) { place_bid(@listing, users(:bob), 1_050) }
    assert_raises(Bids::Place::TooLow) { place_bid(@listing, users(:bob), nil) }
  end

  test "rejects bids on listings that are not active" do
    assert_raises(Bids::Place::Closed) { place_bid(listings(:draft_vase), users(:alice), 5_000) }
    assert_raises(Bids::Place::Closed) { place_bid(listings(:cancelled_clock), users(:alice), 5_000) }
  end

  test "rejects bids past ends_at even while the listing is still active" do
    listing = listings(:expired_print)
    assert_predicate listing, :active?
    assert_raises(Bids::Place::Closed) { place_bid(listing, users(:alice), 5_000) }
  end

  test "admins can't bid" do
    assert_raises(Bids::Place::AdminBid) { place_bid(@listing, users(:admin), 5_000) }
  end

  test "the high bidder can't outbid themselves" do
    place_bid(@listing, users(:alice), 1_000)
    assert_raises(Bids::Place::AlreadyHigh) { place_bid(@listing, users(:alice), 2_000) }
  end

  test "emails the previous high bidder, captured inside the lock" do
    place_bid(@listing, users(:alice), 1_000)
    assert_enqueued_email_with AuctionMailer, :outbid, args: [ users(:alice), @listing ] do
      place_bid(@listing, users(:bob), 1_100)
    end
  end

  test "first bid sends no outbid email" do
    assert_no_enqueued_emails { place_bid(@listing, users(:alice), 1_000) }
  end

  test "broadcasts the neutral panel and history" do
    assert_turbo_stream_broadcasts(@listing, count: 2) { place_bid(@listing, users(:alice), 1_000) }
  end

  test "soft close extends ends_at and enqueues a new close job" do
    listing = create_listing(ends_at: 2.minutes.from_now)
    with_config(:auctions, :soft_close_minutes, 5) do
      assert_enqueued_with(job: Listings::CloseJob, args: [ listing.id ]) do
        place_bid(listing, users(:alice), 1_000)
      end
    end
    assert_in_delta 5.minutes.from_now.to_f, listing.reload.ends_at.to_f, 5
  end

  test "soft close off: ends_at unchanged and no new close job" do
    listing = create_listing(ends_at: 2.minutes.from_now)
    original = listing.ends_at
    assert_no_enqueued_jobs(only: Listings::CloseJob) { place_bid(listing, users(:alice), 1_000) }
    assert_equal original.to_i, listing.reload.ends_at.to_i
  end
end
