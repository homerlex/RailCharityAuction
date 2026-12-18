module Orders
  # Records a refund done outside the app (no gateway refunds in v1). Cancels the shipment if no
  # label exists yet (pending, requested or failed). Locks the order, then the shipment (lock order
  # order -> shipment), so the label job can't create a label between the check and the cancel. If the
  # job's processor call is already in flight, the job records the late label and alerts admins.
  module Refund
    class Error < StandardError; end

    module_function

    def call(order, by:, note:)
      raise Error, "A note is required." if note.blank?

      order.with_lock do
        raise Error, "Only paid orders can be refunded." unless order.paid? || order.fulfilled?

        order.transition_to!(:refunded, refunded_at: Time.current, refunded_by: by, refund_note: note.strip)
        shipment = order.shipment
        if shipment
          shipment.lock! # reloads, so the status and tracking number are current
          shipment.transition_to!(:cancelled) if shipment.tracking_number.blank? && shipment.can_transition_to?(:cancelled)
        end
      end
      order
    end
  end
end
