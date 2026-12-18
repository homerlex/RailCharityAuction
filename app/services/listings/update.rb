module Listings
  # Admin edit. The editing rules live in Listing validations; this also reschedules the close job.
  class Update
    def self.call(listing, attributes)
      old_ends_at = listing.ends_at
      saved = listing.with_lock do
        listing.assign_attributes(attributes)
        listing.save
      end
      if saved && listing.active? && listing.ends_at != old_ends_at
        CloseJob.set(wait_until: listing.ends_at).perform_later(listing.id)
      end
      saved
    end
  end
end
