module Reports
  # The headline numbers shared by the admin dashboard and GET /api/v1/admin/stats, so both count the
  # same way. Each figure is one query, run the first time it is asked for.
  class Stats
    # Paid and fulfilled orders (refunded ones don't count), including shipping.
    def raised_cents = @raised_cents ||= Order.counted_as_raised.sum(:total_cents)

    # Open for bidding now (active and not yet past ends_at).
    def active_listings = @active_listings ||= Listing.open_for_bidding.count
    def ending_within_24h = @ending_within_24h ||= Listing.ending_soon(24.hours).count

    # Won but not paid: awaiting payment, or the last attempt failed.
    def awaiting_payment = @awaiting_payment ||= Order.awaiting_payment_or_failed.count
    # Charged or charging, result not confirmed yet.
    def payment_pending = @payment_pending ||= Order.payment_pending.count
    # Of those, the ones whose automatic reconcile gave up and need an admin.
    def payments_needing_attention = @payments_needing_attention ||= Order.needing_payment_attention.count
    # Every order not yet paid (the API's single figure).
    def pending_payments = awaiting_payment + payment_pending

    # Paid, label not created yet.
    def awaiting_shipment = @awaiting_shipment ||= Shipment.awaiting_label.count
    def failed_shipments = @failed_shipments ||= Shipment.failed.count
  end
end
