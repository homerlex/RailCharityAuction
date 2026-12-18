module Payments
  # Writes a payment outcome onto the attempt and its order, under the order lock, and sends
  # the follow-up emails after commit. Shared by Charge, ReconcileJob and the admin's manual settle.
  module Settle
    module_function

    def succeeded(attempt, gateway_result = nil, reference: nil)
      reference ||= gateway_result&.reference
      shipment = nil
      changed = false
      attempt.order.with_lock do
        attempt.reload
        next unless attempt.pending? || attempt.unknown?

        attempt.transition_to!(:succeeded, gateway_reference: reference,
                                           response: gateway_result&.raw || attempt.response)
        order = attempt.order
        order.transition_to!(:paid, paid_at: Time.current, payment_reference: reference)
        shipment = Shipping::CreateForOrder.call(order)
        changed = true
      end
      return unless changed

      PaymentMailer.receipt(attempt.order).deliver_later
      Shipping::Request.call(shipment) if shipment && Rails.configuration.x.shipping.auto_request_shipment
    end

    def declined(attempt, gateway_result)
      attempt.order.with_lock do
        attempt.reload
        next unless attempt.pending?

        attempt.transition_to!(:declined, error_code: gateway_result.error_code,
                                          error_message: "Card declined", response: gateway_result.raw)
        attempt.order.transition_to!(:payment_failed)
      end
    end

    def unknown(attempt, error)
      attempt.order.with_lock do
        attempt.reload
        next unless attempt.pending?

        attempt.transition_to!(:unknown, error_message: error.message,
                                         response: { "error" => error.class.name, "message" => error.message })
      end
    end

    # The call was cut off before its result was recorded (process died): the gateway may or may
    # not have charged, so the attempt becomes unknown and is reconciled like a timeout.
    def abandoned(attempt)
      attempt.order.with_lock do
        attempt.reload
        next unless attempt.pending?

        attempt.transition_to!(:unknown, error_message: "No result was recorded for this attempt (interrupted)",
                                         response: { "error" => "abandoned" })
      end
    end

    def not_charged(attempt, note: nil)
      changed = false
      attempt.order.with_lock do
        attempt.reload
        next unless attempt.unknown?

        attempt.transition_to!(:not_charged, error_message: note || "Gateway has no charge for this attempt")
        attempt.order.transition_to!(:payment_failed)
        changed = true
      end
      PaymentMailer.failed(attempt.order).deliver_later if changed
    end
  end
end
