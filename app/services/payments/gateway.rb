module Payments
  # Gateway adapter interface. A real gateway (e.g. Stripe) implements the same two methods.
  class Gateway
    Result = Data.define(:status, :reference, :error_code, :raw) do
      def succeeded? = status == :succeeded
      def declined? = status == :declined
    end

    def self.current
      case (configured = Rails.configuration.x.payment_gateway)
      when :stub then StubGateway.new
      when Gateway then configured # an instance, e.g. injected by tests
      else raise ArgumentError, "unknown payment gateway #{Rails.configuration.x.payment_gateway.inspect}"
      end
    end

    # => Result(status: :succeeded|:declined, ...). Raises TimeoutError / GatewayError on transport problems.
    def charge(amount_cents:, currency:, source_token:, idempotency_key:, metadata: {}) = raise NotImplementedError

    # => Result, or nil when the gateway has no charge for this key.
    def fetch_charge(idempotency_key:) = raise NotImplementedError
  end
end
