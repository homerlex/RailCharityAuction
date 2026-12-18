module Listings
  # draft -> active. Publishing is the auction's start; the close job is scheduled for ends_at.
  class Publish
    class Error < StandardError; end

    def self.call(listing)
      listing.with_lock do
        raise Error, "Only draft listings can be published." unless listing.draft?
        raise Error, "End time must be in the future." if listing.ends_at <= Time.current

        listing.transition_to!(:active, published_at: Time.current)
      end
      CloseJob.set(wait_until: listing.ends_at).perform_later(listing.id)
      listing
    end
  end
end
