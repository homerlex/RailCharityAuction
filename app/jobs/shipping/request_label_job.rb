module Shipping
  # Asks the shipping processor for a label (plan §6.4). Idempotent: guarded on state, limited to one
  # run per shipment, and the processor call carries the shipment's idempotency key. Every call
  # writes a shipment_attempts row. No processor call happens inside a DB transaction.
  class RequestLabelJob < ApplicationJob
    queue_as :shipping

    # Solid Queue's default lock duration is 3 minutes; keep it well above the longest call.
    limits_concurrency to: 1, key: ->(shipment_id) { "shipment-#{shipment_id}" }, duration: 15.minutes

    retry_on Shipping::TimeoutError, Shipping::TransientError,
             wait: Rails.env.test? ? 0 : :polynomially_longer,
             attempts: Rails.configuration.x.shipping.retry_attempts do |job, error|
      Shipping::MarkFailed.call(job.arguments.first, error, kind: :retries_exhausted)
    end
    discard_on ActiveRecord::RecordNotFound

    def perform(shipment_id)
      shipment = Shipment.find(shipment_id)
      return if shipment.tracking_number.present? || !shipment.requested?

      attempt = shipment.record_attempt!
      result = processor.create_shipment(idempotency_key: attempt.idempotency_key, address: shipment.address,
                                         parcel: shipment.parcel, scenario: shipment.effective_scenario)
      created = shipment.with_lock do
        next false if shipment.tracking_number.present? || !shipment.requested?

        shipment.label_created!(tracking_number: result.tracking_number, carrier: result.carrier)
        true
      end
      attempt.finish!(result.duplicate ? :duplicate : :success, result)
      ShipmentMailer.label_created(shipment).deliver_later if created
    rescue Shipping::TimeoutError, Shipping::TransientError => e
      attempt&.finish!(e.is_a?(Shipping::TimeoutError) ? :timeout : :transient_error, e)
      shipment&.update!(last_error: e.message, last_error_kind: e.is_a?(Shipping::TimeoutError) ? :timeout : :transient)
      raise
    rescue Shipping::PermanentError => e
      attempt&.finish!(e.is_a?(Shipping::IdempotencyConflictError) ? :idempotency_conflict : :permanent_error, e)
      Shipping::MarkFailed.call(shipment_id, e, kind: :permanent)
    end

    private
      def processor = Shipping::Processor.current
  end
end
