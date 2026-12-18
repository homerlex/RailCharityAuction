module Shipping
  # Admin edit of a shipment's address (stored on the order). Allowed only when Shipment#address_editable?
  # (before the first request, or after a permanent failure, plan §6.5). Locks the order, then the
  # shipment, and checks that against the current status. Records address_updated_at, which decides
  # whether the next retry gets a new key (Shipment#rotate_key_for_retry?).
  module UpdateAddress
    module_function

    def call(shipment, attributes)
      order = shipment.order
      order.with_lock do
        shipment.lock!
        unless shipment.address_editable?
          raise StateMachine::InvalidTransition,
                "the address can only change before the shipment is requested, or after a permanent failure"
        end

        order.assign_attributes(attributes.to_h.stringify_keys.slice(*Order::ADDRESS_FIELDS.map(&:to_s)))
        order.save!(context: :checkout)
        shipment.update!(address_updated_at: Time.current)
      end
      shipment
    rescue ActiveRecord::RecordInvalid
      order.restore_attributes # leave the order clean so it can be locked again
      raise
    end
  end
end
