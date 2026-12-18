module Listings
  # Admin edit. The editing rules live in Listing validations; this also reschedules the close job.
  # Whether the listing can still be edited is checked under the lock, against its current status:
  # it may have closed or been cancelled since the edit page (or the controller's check) loaded it.
  class Update
    NOT_EDITABLE = "Closed or cancelled listings can't be edited.".freeze

    def self.call(listing, attributes)
      old_ends_at = nil
      saved = listing.with_lock do
        old_ends_at = listing.ends_at
        unless listing.editable?
          listing.assign_attributes(attributes) # keep the admin's input on the re-rendered form
          listing.errors.add(:base, NOT_EDITABLE)
          next false
        end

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
