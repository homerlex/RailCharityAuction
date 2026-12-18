module Listings
  # Recurring safety net (every minute): closes active listings past ends_at whose CloseJob was lost.
  class CloseExpiredJob < ApplicationJob
    queue_as :default

    def perform
      Listing.awaiting_close.find_each { |listing| Close.call(listing) }
    end
  end
end
