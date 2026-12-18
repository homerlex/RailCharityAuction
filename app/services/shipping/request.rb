module Shipping
  # pending -> requested, then enqueue the label job (admin "Request shipment", or automatic when
  # config.x.shipping.auto_request_shipment is on). Also the admin retry of a failed shipment.
  module Request
    module_function

    def call(shipment)
      shipment.with_lock { shipment.request! }
      RequestLabelJob.perform_later(shipment.id)
      shipment
    end

    # failed -> requested, then enqueue the label job. The key (and its saved payload) stays the same
    # unless the last failure was permanent and the address was edited since
    # (Shipment#rotate_key_for_retry?, plan §6.5): a label made by a lost response is then recovered
    # instead of duplicated. new_key: true is the admin's explicit choice after an idempotency
    # conflict (Shipment#idempotency_conflict?), and is refused otherwise.
    def retry(shipment, at: Time.current, new_key: false)
      shipment.with_lock do
        raise StateMachine::InvalidTransition, "only failed shipments can be retried" unless shipment.failed?
        if new_key && !shipment.idempotency_conflict?
          raise StateMachine::InvalidTransition, "a new key is only offered after an idempotency conflict"
        end

        key = {}
        if new_key || shipment.rotate_key_for_retry?
          generation = shipment.key_generation + 1
          key = { key_generation: generation, idempotency_key: Shipment.key_for(shipment.id, generation),
                  request_payload: nil }
        end
        shipment.transition_to!(:requested, requested_at: at, reconcile_count: 0, **key)
      end
      RequestLabelJob.perform_later(shipment.id)
      shipment
    end
  end
end
