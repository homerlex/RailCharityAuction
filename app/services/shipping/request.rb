module Shipping
  # pending -> requested, then enqueue the label job (admin "Request shipment", or automatic when
  # config.x.shipping.auto_request_shipment is on).
  module Request
    module_function

    def call(shipment)
      shipment.with_lock { shipment.request! }
      RequestLabelJob.perform_later(shipment.id)
      shipment
    end

    # Admin retry of a failed shipment. Key rules (same key unless permanent failure + address edit)
    # are in Shipment#retry!.
    def retry(shipment)
      shipment.retry!
      RequestLabelJob.perform_later(shipment.id)
      shipment
    end
  end
end
