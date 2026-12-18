require "test_helper"

class ListingsLifecycleTest < ActiveSupport::TestCase
  test "publish starts the auction and schedules the close job" do
    listing = listings(:draft_vase)
    assert_enqueued_with(job: Listings::CloseJob, args: [ listing.id ], at: listing.ends_at) do
      Listings::Publish.call(listing)
    end
    assert_predicate listing.reload, :active?
    assert listing.published_at
  end

  test "publish refuses non-drafts and past end times" do
    assert_raises(Listings::Publish::Error) { Listings::Publish.call(listings(:lamp)) }
    listing = listings(:draft_vase)
    listing.update_column(:ends_at, 1.hour.ago)
    assert_raises(Listings::Publish::Error) { Listings::Publish.call(listing) }
  end

  test "cancel notifies bidders and is limited to draft or active listings" do
    listing = listings(:lamp)
    place_bid(listing, users(:alice), 1_000)
    assert_enqueued_email_with(AuctionMailer, :listing_cancelled, args: [ users(:alice), listing ]) do
      Listings::Cancel.call(listing)
    end
    assert_predicate listing.reload, :cancelled?

    sold = create_order.listing
    assert_raises(Listings::Cancel::Error) { Listings::Cancel.call(sold) }
    assert_raises(Listings::Cancel::Error) { Listings::Cancel.call(listings(:cancelled_clock)) }
  end

  test "update reschedules the close job when an active listing's end moves" do
    listing = listings(:lamp)
    new_end = listing.ends_at + 1.day
    assert_enqueued_with(job: Listings::CloseJob, args: [ listing.id ]) do
      assert Listings::Update.call(listing, ends_at: new_end)
    end
    assert_no_enqueued_jobs(only: Listings::CloseJob) { Listings::Update.call(listing, title: "Renamed") }
    assert_not Listings::Update.call(listing, title: "")
  end

  test "update refuses a listing that closed after the edit page loaded it" do
    listing = create_listing(ends_at: 1.hour.from_now)
    stale = Listing.find(listing.id) # loaded while still active
    travel 2.hours do
      Listings::Close.call(listing)
      assert_not Listings::Update.call(stale, title: "Too late")
    end
    assert_includes stale.errors[:base], Listings::Update::NOT_EDITABLE
    assert_equal "Too late", stale.title, "the admin's input stays on the form"
    listing.reload
    assert_predicate listing, :unsold?
    assert_not_equal "Too late", listing.title
  end
end
