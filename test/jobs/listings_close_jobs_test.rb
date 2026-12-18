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

  test "recurring schedule lists the sweepers" do
    schedule = YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true)
    classes = schedule.fetch("production").values.filter_map { it["class"] }
    assert_includes classes, "Listings::CloseExpiredJob"
    assert_includes classes, "Payments::SweepUnknownJob"
    assert_includes classes, "Shipping::ReconcileJob"
  end
end
