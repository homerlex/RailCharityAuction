# Payments domain: gateway adapter, stub, charge and reconcile. Errors raised by gateways:
module Payments
  class Error < StandardError; end
  # Transport problem: we don't know whether the gateway charged the card.
  class TimeoutError < Error; end
  class GatewayError < Error; end
  # Same idempotency key sent with a different request.
  class IdempotencyConflictError < Error; end
end
