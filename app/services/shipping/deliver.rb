module Shipping
  # Records physical delivery (admin "Mark delivered"). Locks the order, then the shipment (the lock
  # order), so the order's status is current: a paid order becomes fulfilled, a refunded one stays
  # refunded (the parcel still arrived). Emails the winner after commit.
  module Deliver
    module_function

    def call(shipment, at: Time.current)
      order = shipment.order
      order.with_lock do
        shipment.transition_to!(:delivered, delivered_at: at)
        order.transition_to!(:fulfilled) if order.paid?
      end
      ShipmentMailer.delivered(shipment).deliver_later
      shipment
    end
  end
end
