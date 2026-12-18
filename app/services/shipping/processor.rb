module Shipping
  # Shipping provider adapter interface. A real provider (EasyPost, Shippo) implements create_shipment.
  class Processor
    Result = Data.define(:tracking_number, :carrier, :duplicate, :raw)

    def self.current
      case (configured = Rails.configuration.x.shipping_processor)
      when :stub, nil then StubProcessor.new
      when Processor then configured # an instance, e.g. injected by tests
      else raise ArgumentError, "unknown shipping processor #{configured.inspect}"
      end
    end

    # => Result. Raises TimeoutError / TransientError (retryable) or PermanentError (not retryable).
    def create_shipment(idempotency_key:, address:, parcel:, scenario: nil) = raise NotImplementedError
  end
end
