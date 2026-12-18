module Api
  module V1
    module Admin
      class StatsController < BaseController
        def show
          @stats = {
            raised_cents: Order.counted_as_raised.sum(:total_cents),
            active_listings: Listing.open_for_bidding.count,
            pending_payments: Order.where(status: %w[awaiting_payment payment_pending payment_failed]).count,
            pending_shipments: Shipment.where(status: %w[pending requested]).count,
            failed_shipments: Shipment.failed.count
          }
        end
      end
    end
  end
end
