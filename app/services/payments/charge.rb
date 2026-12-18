module Payments
  # Three-step charge: lock -> check -> record pending attempt -> commit, then call the gateway with
  # no transaction open, then lock again and record the result (plan §5).
  class Charge
    Result = Data.define(:status, :attempt, :message) do
      def succeeded? = status == :succeeded
    end

    def self.call(...) = new(...).call

    def initialize(order:, source_token:, form_token:, address: {}, gateway: Gateway.current)
      @order = order
      @source_token = source_token.to_s.delete(" -")
      @form_token = form_token.to_s
      @address = address.to_h.symbolize_keys.slice(*Order::ADDRESS_FIELDS)
      @gateway = gateway
    end

    def call
      prepared = prepare
      return prepared if prepared.is_a?(Result)

      attempt = prepared
      outcome = begin
        @gateway.charge(amount_cents: attempt.amount_cents, currency: "usd", source_token: @source_token,
                        idempotency_key: attempt.idempotency_key, metadata: { order_id: @order.id })
      rescue TimeoutError, GatewayError => e
        e
      end
      record(attempt, outcome)
    end

    private
      # Step 1. Returns a Result (nothing to charge) or the new pending attempt.
      def prepare
        @order.with_lock do
          return Result.new(:already_paid, nil, "This order is already paid.") if @order.paid? || @order.fulfilled?
          if @order.payment_pending?
            return Result.new(:pending, @order.latest_payment_attempt, "We're still confirming your earlier payment.")
          end
          if @form_token.present? && (existing = @order.payment_attempts.find_by(form_token: @form_token))
            return result_for_existing(existing)
          end
          return Result.new(:invalid, nil, "This order can't be paid.") unless @order.payable?
          return Result.new(:invalid, nil, "Enter a card number.") if @source_token.blank?
          return Result.new(:invalid, nil, "The form expired. Please try again.") if @form_token.blank?

          @order.assign_attributes(@address)
          unless @order.valid?(:checkout)
            message = @order.errors.full_messages.to_sentence
            @order.restore_attributes(Order::ADDRESS_FIELDS.map(&:to_s))
            return Result.new(:invalid, nil, message)
          end

          @order.save!(context: :checkout) # snapshot the address
          @order.transition_to!(:payment_pending)
          @order.payment_attempts.create!(
            idempotency_key: "order-#{@order.id}-#{SecureRandom.uuid}", form_token: @form_token,
            source_fingerprint: PaymentAttempt.fingerprint(@source_token), amount_cents: @order.total_cents
          )
        end
      end

      # Step 3.
      def record(attempt, outcome)
        case outcome
        when Gateway::Result
          outcome.succeeded? ? Settle.succeeded(attempt, outcome) : Settle.declined(attempt, outcome)
        else
          Settle.unknown(attempt, outcome)
          ReconcileJob.set(wait: 1.minute).perform_later(attempt.id)
        end
        build_result(attempt.reload)
      end

      def result_for_existing(attempt) = build_result(attempt)

      def build_result(attempt)
        case attempt.status
        when "succeeded" then Result.new(:succeeded, attempt, "Payment received. Thank you!")
        when "declined" then Result.new(:declined, attempt, "Your card was declined (#{attempt.error_code}). Please try another card.")
        when "not_charged" then Result.new(:declined, attempt, "Your card was not charged. Please try again.")
        else Result.new(:pending, attempt, "We're confirming your payment. You won't be charged twice.")
        end
      end
  end
end
