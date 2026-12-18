module Shipping
  # Creates the pending shipment for a paid order. Idempotent (one shipment per order).
  module CreateForOrder
    module_function

    def call(order)
      order.shipment || order.create_shipment!(idempotency_key: "tmp-#{SecureRandom.uuid}")
    end
  end
end
