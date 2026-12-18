# Shipping domain: processor adapter, stub, label requests. Errors raised by processors:
module Shipping
  class Error < StandardError; end
  # Retryable.
  class TimeoutError < Error; end
  class TransientError < Error; end
  # Not retryable (e.g. invalid_address).
  class PermanentError < Error; end
  # Same idempotency key sent with a different payload.
  class IdempotencyConflictError < PermanentError; end
end
