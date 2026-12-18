module Listings
  # Closes an expired active listing. Idempotent: does nothing unless the listing is active and
  # past ends_at, so early or repeated jobs are harmless (plan §4).
  class Close
    def self.call(listing_or_id) = new(listing_or_id).call

    def initialize(listing_or_id)
      @listing = listing_or_id.is_a?(Listing) ? listing_or_id : Listing.find(listing_or_id)
    end

    def call
      order = nil
      closed = false

      @listing.with_lock do
        now = Time.current
        next unless @listing.active? && @listing.ends_at <= now

        high_bid = @listing.high_bid
        if high_bid && @listing.reserve_met?
          @listing.transition_to!(:sold, closed_at: now)
          order = create_order!(high_bid, now)
        else
          @listing.transition_to!(:unsold, closed_at: now)
        end
        closed = true
      end

      notify(order) if closed
      @listing
    end

    private
      def create_order!(high_bid, now)
        Order.create!(
          listing: @listing, user: high_bid.user, amount_cents: high_bid.amount_cents,
          shipping_cents: Rails.configuration.x.shipping.flat_rate_cents,
          payment_due_at: now + Rails.configuration.x.auctions.payment_window_days.days
        )
      end

      def notify(order)
        Listings::Broadcast.call(@listing)
        AuctionMailer.won(order).deliver_later if order
        losers = User.where(id: @listing.bids.select(:user_id))
        losers = losers.where.not(id: order.user_id) if order
        losers.find_each { |user| AuctionMailer.not_won(user, @listing).deliver_later }
      end
  end
end
