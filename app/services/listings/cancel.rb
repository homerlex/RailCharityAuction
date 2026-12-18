module Listings
  # Cancels a draft or active listing and tells everyone who bid. Sold listings are never cancelled:
  # their order is cancelled or refunded instead (plan §4, §7).
  class Cancel
    class Error < StandardError; end

    def self.call(listing)
      listing.with_lock do
        raise Error, "Only draft or active listings can be cancelled." unless listing.draft? || listing.active?

        listing.transition_to!(:cancelled, closed_at: Time.current)
      end
      User.where(id: listing.bids.select(:user_id)).find_each do |user|
        AuctionMailer.listing_cancelled(user, listing).deliver_later
      end
      Listings::Broadcast.call(listing)
      listing
    end
  end
end
