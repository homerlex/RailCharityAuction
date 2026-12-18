module Listings
  # Recurring safety net (every minute): closes active listings past ends_at whose CloseJob was lost.
  class CloseExpiredJob < ApplicationJob
    queue_as :default

    def perform
      # One listing that can't close must not stop the rest: report it and move on. It stays awaiting
      # close, so it is retried (and reported) every run until someone fixes it.
      Listing.awaiting_close.find_each do |listing|
        Close.call(listing)
      rescue StandardError => e
        Rails.error.report(e, handled: true, context: { listing_id: listing.id, job: self.class.name })
      end
    end
  end
end
