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
      # Checked under the shipment lock: nil once a label exists or the shipment is no longer
      # requested (e.g. cancelled by a refund while this job was queued).
      attempt = shipment.record_attempt!
      return unless attempt

      # Always the payload saved for this key, never a rebuilt one: an address or parcel change can't
      # reach the provider under a key that already carried a different request.
      payload = shipment.request_payload
      result = processor.create_shipment(idempotency_key: attempt.idempotency_key,
                                         address: payload["address"].symbolize_keys,
                                         parcel: payload["parcel"].symbolize_keys, scenario: shipment.effective_scenario)
      recorded = record_label(shipment, result)
      attempt.finish!(result.duplicate ? :duplicate : :success, result)
      case recorded
      when :created then ShipmentMailer.label_created(shipment).deliver_later
      when :after_cancellation then AdminMailer.label_after_cancellation(shipment).deliver_later
      end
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

      # Writes the label under the shipment lock, against its current status. A shipment cancelled
      # while the call was in flight (refund) keeps its status; the label is stored on it so an admin
      # can void it with the carrier.
      def record_label(shipment, result)
        shipment.with_lock do
          if shipment.requested? && shipment.tracking_number.blank?
            shipment.label_created!(tracking_number: result.tracking_number, carrier: result.carrier)
            :created
          elsif shipment.cancelled? && shipment.tracking_number.blank?
            shipment.update!(tracking_number: result.tracking_number, carrier: result.carrier,
                             last_error: "Label created after the shipment was cancelled. Void it with the carrier.")
            :after_cancellation
          end
        end
      end
  end
end
