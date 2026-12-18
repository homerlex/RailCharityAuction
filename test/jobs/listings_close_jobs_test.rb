require "test_helper"

class ListingsCloseJobsTest < ActiveJob::TestCase
  test "CloseJob closes an expired listing and ignores missing ones" do
    listing = listings(:expired_print)
    Listings::CloseJob.perform_now(listing.id)
    assert_predicate listing.reload, :unsold?
    assert_nothing_raised { Listings::CloseJob.perform_now(-1) }
  end

  test "CloseExpiredJob closes every active listing past ends_at and nothing else" do
    Listings::CloseExpiredJob.perform_now
    assert_predicate listings(:expired_print).reload, :unsold?
    assert_predicate listings(:lamp).reload, :active?
  end

  test "CloseExpiredJob reports a listing that can't close and still closes the others" do
    broken = create_listing(ends_at: 1.hour.from_now)
    place_bid(broken, users(:alice), 1_500)
    # Corrupt data the order can't hold: amount + shipping overflows even a bigint.
    broken.high_bid.update_column(:amount_cents, 9_223_372_036_854_775_000)
    fine = create_listing(ends_at: 1.hour.from_now)
    place_bid(fine, users(:bob), 1_500)

    reported = []
    subscriber = Object.new
    subscriber.define_singleton_method(:report) { |error, **context| reported << [ error, context ] }
    Rails.error.subscribe(subscriber)
    travel 2.hours do
      assert_nothing_raised { Listings::CloseExpiredJob.perform_now }
    end

    assert_predicate fine.reload, :sold?
    assert_predicate broken.reload, :active?
    assert_equal 1, reported.size
    assert_equal broken.id, reported.first.last[:context][:listing_id]
  ensure
    Rails.error.unsubscribe(subscriber) if subscriber
  end

  test "recurring schedule lists the sweepers" do
    schedule = YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true)
    classes = schedule.fetch("production").values.filter_map { it["class"] }
    assert_includes classes, "Listings::CloseExpiredJob"
    assert_includes classes, "Payments::SweepUnknownJob"
    assert_includes classes, "Shipping::ReconcileJob"
  end
end
