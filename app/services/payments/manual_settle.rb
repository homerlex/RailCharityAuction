module Payments
  # Admin settles a payment stuck in payment_pending by hand (plan §5, §7).
  module ManualSettle
    class Error < StandardError; end

    module_function

    def mark_paid(order, reference:)
      raise Error, "Enter the gateway reference." if reference.blank?

      Settle.succeeded(pending_attempt(order), reference: reference.strip)
    end

    def mark_not_charged(order)
      Settle.not_charged(pending_attempt(order), note: "Marked not charged by an admin")
    end

    # The unknown attempt to settle. An attempt still `pending` after sweep_after was interrupted
    # (see SweepUnknownJob) and is marked unknown first; a newer one may still be in flight.
    def pending_attempt(order)
      raise Error, "Only orders with a payment pending can be settled by hand." unless order.payment_pending?

      stale = order.payment_attempts.pending.where(updated_at: ...Rails.configuration.x.payments.sweep_after.ago).last
      Settle.abandoned(stale) if stale
      order.payment_attempts.unknown.last ||
        raise(Error, "There is no unknown payment attempt to settle. A payment in progress can't be settled by hand.")
    end
  end
end
