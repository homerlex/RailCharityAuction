module Admin
  class DashboardController < BaseController
    def show
      limit = Rails.configuration.x.payments.reconcile_limit
      @stats = {
        active_listings: Listing.open_for_bidding.count,
        ending_24h: Listing.ending_soon(24.hours).count,
        awaiting_payment: Order.awaiting_payment_or_failed.count,
        payment_pending: Order.payment_pending.count,
        payment_needs_attention: Order.payment_pending.joins(:payment_attempts)
                                      .where(payment_attempts: { status: "unknown", reconcile_count: limit.. }).distinct.count,
        awaiting_shipment: Shipment.where(status: %w[pending requested]).count,
        failed_shipments: Shipment.failed.count,
        raised_cents: Order.counted_as_raised.sum(:total_cents)
      }
    end
  end
end
