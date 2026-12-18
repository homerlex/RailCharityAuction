require "test_helper"

# Runs the demo seed script at a small size so it keeps working as models change. Non-transactional:
# it commits through real services, so it cleans up after itself.
class SeedsDemoTest < ActiveSupport::TestCase
  self.use_transactional_tests = false
  fixtures []

  setup { wipe }
  teardown { wipe }

  test "refuses to run in production" do
    Rails.stub_env("production") do
      assert_raises(Seeds::Demo::ProductionError) { Seeds::Demo.new(items: 60, users: 10, images: false, out: nil).call }
    end
  end

  test "seeds every status with consistent data, and is repeatable" do
    demo = Seeds::Demo.new(items: 60, users: 10, images: false, out: nil).call

    assert_equal Listing.statuses.keys.sort, Listing.distinct.pluck(:status).sort
    assert_equal Order.statuses.keys.sort, Order.distinct.pluck(:status).sort
    assert_equal (Shipment.statuses.keys - [ "cancelled" ]).sort, (Shipment.distinct.pluck(:status) - [ "cancelled" ]).sort
    assert Shipment.failed.where(last_error_kind: "permanent").exists?
    assert Shipment.failed.where(last_error_kind: "timeout").exists?
    assert Shipment.where.not(simulate_scenario: nil).exists?

    one_page = Category.find_by!(name: "Home & Garden")
    assert_equal 24, Listing.open_for_bidding.where(category: one_page).count
    assert_equal 0, Category.find_by!(name: "Services").listings.count
    assert_equal 1, Category.find_by!(name: "Vintage Toys").listings.count

    Listing.includes(:high_bid).find_each do |listing|
      expected = listing.high_bid ? listing.high_bid.amount_cents : listing.starting_price_cents
      assert_equal expected, listing.current_price_cents, "listing #{listing.id} price"
      assert_equal listing.bids.count, listing.bids_count
    end
    Listing.sold.find_each { |listing| assert_equal 1, Order.where(listing: listing).count }
    assert_equal 0, Order.joins(:listing).where.not(listings: { status: "sold" }).count

    assert User.find_by!(email_address: "admin@demo.test").admin?
    assert User.find_by!(email_address: "bidder1@demo.test").authenticate("password")
    assert demo.counts[:listings].any?

    # A second run with the same seed adds listings (with reused placeholder photos) but no users.
    assert_no_difference("User.count") { Seeds::Demo.new(items: 50, users: 10, images: true, out: nil).call }
    assert_operator ActiveStorage::Attachment.where(record_type: "Listing").count, :>, ActiveStorage::Blob.count
    assert_raises(ArgumentError) { Seeds::Demo.new(items: 10, out: nil).call }
  end

  test "reset removes auction data and demo users only" do
    keeper = User.create!(name: "Keep Me", email_address: "keep-#{SecureRandom.hex(3)}@example.com", password: "password123")
    old_category = Category.create!(name: "Old Category")
    User.create!(name: "Old Demo", email_address: "old@demo.test", password: "password123")
    out = StringIO.new
    Seeds::Demo.new(items: 50, users: 5, images: false, reset: true, out: out).call
    assert_equal 50, Listing.count
    assert_not Category.exists?(old_category.id)
    assert_not User.exists?(email_address: "old@demo.test")
    assert User.exists?(keeper.id)
    assert_match "Demo logins", out.string
  ensure
    keeper&.delete
  end

  private
    def wipe
      ShipmentAttempt.delete_all
      Shipment.delete_all
      PaymentAttempt.delete_all
      Order.delete_all
      Listing.update_all(high_bid_id: nil)
      Bid.delete_all
      ActiveStorage::Attachment.delete_all
      ActiveStorage::Blob.delete_all
      Listing.delete_all
      Category.delete_all
      StubPaymentCharge.delete_all
      StubShippingRecord.delete_all
      Session.delete_all
      ApiToken.delete_all
      User.where("email_address LIKE ?", "%@demo.test").delete_all
    end
end

module Rails
  # Test helper: pretend to run in another environment for the block.
  def self.stub_env(name)
    original = @_env
    @_env = ActiveSupport::EnvironmentInquirer.new(name)
    yield
  ensure
    @_env = original
  end
end
