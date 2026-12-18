module Payments
  # Stub gateway. Its "remote" state lives in stub_payment_charges. Magic test cards pick the outcome
  # (keep this table in sync with README "Payments (stub)").
  class StubGateway < Gateway
    CARDS = {
      "4242424242424242" => :success,
      "4000000000000002" => :card_declined,
      "4000000000009995" => :insufficient_funds,
      "4000000000000119" => :timeout_before_charge,
      "4000000000000259" => :timeout_after_charge
    }.freeze

    # Set by tests to assert that no gateway call happens inside a DB transaction.
    class_attribute :assert_no_transaction, default: false
    class_attribute :calls, default: 0

    def charge(amount_cents:, currency:, source_token:, idempotency_key:, metadata: {})
      guard_transaction!
      self.class.calls += 1

      card = source_token.to_s.delete(" -")
      fingerprint = Digest::SHA256.hexdigest([ amount_cents, currency, card ].join("|"))

      if (existing = StubPaymentCharge.find_by(idempotency_key: idempotency_key))
        raise IdempotencyConflictError, "idempotency key reused with a different request" if existing.request_fingerprint != fingerprint

        return to_result(existing)
      end

      behaviour = CARDS.fetch(card, :card_declined)
      raise TimeoutError, "gateway timed out (before charge)" if behaviour == :timeout_before_charge

      record = StubPaymentCharge.create!(
        idempotency_key: idempotency_key, request_fingerprint: fingerprint, amount_cents: amount_cents,
        outcome: %i[success timeout_after_charge].include?(behaviour) ? "succeeded" : "declined",
        reference: "ch_stub_#{SecureRandom.hex(8)}",
        error_code: %i[card_declined insufficient_funds].include?(behaviour) ? behaviour.to_s : nil
      )
      raise TimeoutError, "gateway timed out (after charge)" if behaviour == :timeout_after_charge

      to_result(record)
    end

    def fetch_charge(idempotency_key:)
      guard_transaction!
      record = StubPaymentCharge.find_by(idempotency_key: idempotency_key)
      record && to_result(record)
    end

    private
      def to_result(record)
        Result.new(
          status: record.outcome.to_sym,
          reference: record.outcome == "succeeded" ? record.reference : nil,
          error_code: record.error_code,
          raw: { "id" => record.reference, "outcome" => record.outcome, "error_code" => record.error_code }
        )
      end

      def guard_transaction!
        return unless self.class.assert_no_transaction

        open = ActiveRecord::Base.connection.open_transactions
        raise "gateway called inside a DB transaction (#{open} open)" if open.positive?
      end
  end
end
