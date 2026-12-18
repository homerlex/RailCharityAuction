module Payments
  # Settles an `unknown` attempt by asking the gateway whether it charged (plan §5).
  # Returns :succeeded, :not_charged, :retry, :gave_up or :skipped.
  class Reconcile
    def self.call(...) = new(...).call

    def initialize(attempt, gateway: Gateway.current)
      @attempt = attempt
      @gateway = gateway
    end

    def call
      return :skipped unless @attempt.unknown?

      found = @gateway.fetch_charge(idempotency_key: @attempt.idempotency_key)
      if found.nil?
        Settle.not_charged(@attempt)
        :not_charged
      elsif found.succeeded?
        Settle.succeeded(@attempt, found)
        :succeeded
      else
        # The gateway recorded a decline for this key: the card wasn't charged.
        Settle.not_charged(@attempt, note: "Declined (#{found.error_code})")
        :not_charged
      end
    rescue TimeoutError, GatewayError
      count = bump_reconcile_count
      if count >= Rails.configuration.x.payments.reconcile_limit
        AdminMailer.payment_unresolved(@attempt.order).deliver_later if count == Rails.configuration.x.payments.reconcile_limit
        :gave_up
      else
        :retry
      end
    end

    private
      def bump_reconcile_count
        @attempt.with_lock do
          @attempt.update!(reconcile_count: @attempt.reconcile_count + 1)
          @attempt.reconcile_count
        end
      end
  end
end
