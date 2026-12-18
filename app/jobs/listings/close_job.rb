module Listings
  class CloseJob < ApplicationJob
    queue_as :default
    discard_on ActiveRecord::RecordNotFound

    # Safe to run early, late or twice: Listings::Close checks status and ends_at under a lock.
    def perform(listing_id)
      Close.call(listing_id)
    end
  end
end
