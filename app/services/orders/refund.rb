module Orders
  # Records a refund done outside the app (no gateway refunds in v1). Cancels the shipment if
  # no label exists yet.
  module Refund
    class Error < StandardError; end

    module_function

    def call(order, by:, note:)
      raise Error, "A note is required." if note.blank?

      order.with_lock do
        raise Error, "Only paid orders can be refunded." unless order.paid? || order.fulfilled?

        order.transition_to!(:refunded, refunded_at: Time.current, refunded_by: by, refund_note: note.strip)
        shipment = order.shipment
        shipment.transition_to!(:cancelled) if shipment&.can_transition_to?(:cancelled) && shipment.tracking_number.blank?
      end
      order
    end
  end
end
