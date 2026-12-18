module Shipping
  # Stub shipping provider. Its "remote" state lives in stub_shipping_records: every call is recorded
  # under its idempotency key (with a fingerprint of the payload), and a label exists once a call
  # succeeded. The scenario (README "Shipping (stub)") is chosen per shipment or globally through
  # config.x.shipping_stub.scenario.
  class StubProcessor < Processor
    CARRIERS = %w[USPS UPS FedEx].freeze

    def create_shipment(idempotency_key:, address:, parcel:, scenario: nil)
      scenario = (scenario.presence || Rails.configuration.x.shipping_stub.scenario.presence || "success").to_s
      latency = Rails.configuration.x.shipping_stub.latency_ms.to_i
      sleep(latency / 1000.0) if latency.positive?

      fingerprint = Digest::SHA256.hexdigest(JSON.generate([ address.to_h.stringify_keys.sort, parcel.to_h.stringify_keys.sort ]))
      record = find_or_create_record(idempotency_key, fingerprint)
      if record.request_fingerprint != fingerprint
        raise IdempotencyConflictError, "idempotency_conflict: key #{idempotency_key} was already used with a different payload"
      end

      record.increment!(:call_count)
      # Same key + same payload always gets the label made earlier (idempotent replay).
      return result(record, duplicate: scenario == "duplicate") if record.tracking_number.present?

      case scenario
      when "timeout"
        raise TimeoutError, "shipping provider timed out"
      when "permanent_failure"
        raise PermanentError, "invalid_address: the provider rejected the address"
      when "timeout_after_commit"
        issue_label!(record)
        raise TimeoutError, "shipping provider timed out after creating the label (response lost)"
      when /\Aflaky:(\d+)\z/
        limit = Regexp.last_match(1).to_i
        raise TransientError, "provider unavailable (call #{record.call_count} of #{limit} failing)" if record.call_count <= limit
      when "slow"
        sleep(Rails.configuration.x.shipping_stub.slow_ms.to_i / 1000.0)
      end

      issue_label!(record)
      result(record, duplicate: scenario == "duplicate")
    end

    private
      def find_or_create_record(key, fingerprint)
        StubShippingRecord.find_or_create_by!(idempotency_key: key) { |r| r.request_fingerprint = fingerprint }
      rescue ActiveRecord::RecordNotUnique
        StubShippingRecord.find_by!(idempotency_key: key)
      end

      def issue_label!(record)
        record.update!(tracking_number: "STUB#{SecureRandom.alphanumeric(14).upcase}", carrier: CARRIERS.sample)
      end

      def result(record, duplicate:)
        Result.new(tracking_number: record.tracking_number, carrier: record.carrier, duplicate: duplicate,
                   raw: { "tracking_number" => record.tracking_number, "carrier" => record.carrier,
                          "duplicate" => duplicate, "call_count" => record.call_count })
      end
  end
end
