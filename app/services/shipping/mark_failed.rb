module Shipping
  # Marks a requested shipment failed and alerts admins. Safe to call twice.
  module MarkFailed
    module_function

    # kind: :permanent, :retries_exhausted or :stuck
    def call(shipment_id, error, kind:)
      shipment = Shipment.find_by(id: shipment_id)
      return unless shipment

      message = error.is_a?(Exception) ? error.message : error.to_s
      error_kind = case kind
      when :permanent then :permanent
      when :stuck then :stuck
      else error.is_a?(Shipping::TimeoutError) ? :timeout : :transient
      end

      failed = shipment.with_lock do
        next false unless shipment.requested?

        shipment.mark_failed!(message: message, kind: error_kind)
        true
      end
      AdminMailer.shipment_failed(shipment, kind.to_s).deliver_later if failed
      failed
    end
  end
end
