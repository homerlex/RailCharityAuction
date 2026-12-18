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

    # failed -> requested, then enqueue the label job. The key stays the same unless the last failure
    # was permanent and the address was edited since (Shipment#rotate_key_for_retry?, plan §6.5): a
    # label made by a lost response is then recovered instead of duplicated.
    def retry(shipment, at: Time.current)
      shipment.with_lock do
        raise StateMachine::InvalidTransition, "only failed shipments can be retried" unless shipment.failed?

        key = {}
        if shipment.rotate_key_for_retry?
          generation = shipment.key_generation + 1
          key = { key_generation: generation, idempotency_key: Shipment.key_for(shipment.id, generation) }
        end
        shipment.transition_to!(:requested, requested_at: at, reconcile_count: 0, **key)
      end
      RequestLabelJob.perform_later(shipment.id)
      shipment
    end
  end
end
