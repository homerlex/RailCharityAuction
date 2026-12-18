module Bids
  # Places a bid under a row lock on the listing (plan §3.3).
  class Place
    class Error < StandardError; end
    class Closed < Error
      def initialize(msg = "This auction has ended.") = super
    end
    class AdminBid < Error
      def initialize(msg = "Admins can't bid.") = super
    end
    class TooLow < Error; end
    class TooHigh < Error; end
    # The high bidder may raise their own bid only while a reserve is unmet; otherwise it would just
    # push up their own price.
    class AlreadyHigh < Error
      def initialize(msg = "You're already the high bidder.") = super
    end

    def self.call(...) = new(...).call

    def initialize(listing:, user:, amount_cents:)
      @listing = listing
      @user = user
      @amount_cents = amount_cents
    end

    def call
      previous_high_bidder = nil
      bid = nil
      ends_at_changed = false

      @listing.with_lock do
        now = Time.current
        raise Closed unless @listing.biddable?(now)
        raise AdminBid if @user.admin?

        minimum = @listing.minimum_next_bid_cents
        if @amount_cents.nil? || @amount_cents < minimum
          raise TooLow, "Your bid must be at least #{Money.format(minimum)}."
        end
        if @amount_cents > Listing.max_bid_cents
          raise TooHigh, "Bids can't be more than #{Money.format(Listing.max_bid_cents)}."
        end
        raising_own_bid = @listing.high_bid&.user_id == @user.id
        raise AlreadyHigh if raising_own_bid && @listing.reserve_met?

        previous_high_bidder = @listing.high_bid&.user unless raising_own_bid
        bid = @listing.bids.create!(user: @user, amount_cents: @amount_cents)
        @listing.current_price_cents = @amount_cents
        @listing.high_bid = bid
        @listing.extend_for_soft_close!(now)
        ends_at_changed = @listing.ends_at_changed?
        @listing.save!
      end

      @listing.reload
      Listings::Broadcast.call(@listing)
      AuctionMailer.outbid(previous_high_bidder, @listing).deliver_later if previous_high_bidder
      Listings::CloseJob.set(wait_until: @listing.ends_at).perform_later(@listing.id) if ends_at_changed
      bid
    rescue ActiveRecord::RecordNotUnique
      raise TooLow, "Someone just placed that amount. Please bid higher."
    end
  end
end
