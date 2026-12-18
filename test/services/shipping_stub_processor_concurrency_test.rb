require "test_helper"

# Two calls with the same key overlap. Needs real transactions and its own cleanup.
class ShippingStubProcessorConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup { @key = "conc-#{SecureRandom.hex(6)}" }
  teardown { StubShippingRecord.where(idempotency_key: @key).delete_all }

  test "overlapping calls with the same key issue one label and both get it" do
    address = { name: "A", line1: "1 Main St", city: "Springfield", region: "IL", postal_code: "62701", country: "US" }
    parcel = Rails.configuration.x.shipping.default_parcel
    # Create the remote record first so both calls race on the label, not on the insert.
    StubShippingRecord.create!(idempotency_key: @key, request_fingerprint: fingerprint(address, parcel))

    # "slow" sleeps before issuing the label, which is when an unlocked second call would slip in.
    tracking_numbers = with_config(:shipping_stub, :slow_ms, 200) do
      gate = Queue.new
      threads = Array.new(2) do
        Thread.new do
          gate.pop
          ActiveRecord::Base.connection_pool.with_connection do
            Shipping::StubProcessor.new.create_shipment(idempotency_key: @key, address: address, parcel: parcel,
                                                        scenario: "slow").tracking_number
          end
        end
      end
      2.times { gate << true }
      threads.map(&:value)
    end

    record = StubShippingRecord.find_by!(idempotency_key: @key)
    assert_equal [ record.tracking_number ] * 2, tracking_numbers
    assert_equal 2, record.call_count
  end

  private
    def fingerprint(address, parcel)
      Digest::SHA256.hexdigest(JSON.generate([ address.stringify_keys.sort, parcel.to_h.stringify_keys.sort ]))
    end
end
