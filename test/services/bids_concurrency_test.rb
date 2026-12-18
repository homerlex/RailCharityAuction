require "test_helper"

# Two threads bid at the same moment. Needs real transactions and its own cleanup.
class BidsConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false
  THREADS = 4

  setup do
    @category = Category.create!(name: "Concurrency #{SecureRandom.hex(4)}")
    @admin = User.create!(name: "Conc Admin", email_address: "conc-admin-#{SecureRandom.hex(4)}@example.com",
                          password: "password123", role: :admin)
    @bidders = Array.new(THREADS) do |i|
      User.create!(name: "Racer #{i}", email_address: "racer-#{i}-#{SecureRandom.hex(4)}@example.com", password: "password123")
    end
    @listing = Listing.create!(title: "Race", description: "d", category: @category, created_by: @admin,
                               starting_price_cents: 1_000, min_increment_cents: 100, ends_at: 1.hour.from_now,
                               status: :active, published_at: Time.current)
  end

  teardown do
    Listing.where(id: @listing.id).update_all(high_bid_id: nil)
    Bid.where(listing_id: @listing.id).delete_all
    Listing.where(id: @listing.id).delete_all
    User.where(id: @bidders.map(&:id) + [ @admin.id ]).delete_all
    @category.delete
  end

  test "exactly one bid wins at a given amount and current price matches the high bid" do
    assert ActiveRecord::Base.connection_pool.size >= THREADS, "test DB pool must be at least #{THREADS}"
    gate = Queue.new
    results = @bidders.map do |bidder|
      Thread.new do
        gate.pop
        ActiveRecord::Base.connection_pool.with_connection do
          Bids::Place.call(listing: Listing.find(@listing.id), user: bidder, amount_cents: 1_000)
          :ok
        rescue Bids::Place::Error => e
          e.class
        end
      end
    end
    THREADS.times { gate << true }
    outcomes = results.map(&:value)

    assert_equal 1, outcomes.count(:ok)
    assert_equal THREADS - 1, outcomes.count(Bids::Place::TooLow)
    @listing.reload
    assert_equal 1, @listing.bids.count
    assert_equal 1, @listing.bids_count
    assert_equal @listing.high_bid.amount_cents, @listing.current_price_cents
  end
end
