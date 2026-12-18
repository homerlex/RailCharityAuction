require "test_helper"

class ShippingStubProcessorTest < ActiveSupport::TestCase
  setup do
    @processor = Shipping::StubProcessor.new
    @address = { name: "A", line1: "1 Main St", city: "Springfield", region: "IL", postal_code: "62701", country: "US" }
    @parcel = Rails.configuration.x.shipping.default_parcel
  end

  def create(key = "k-#{SecureRandom.hex(4)}", scenario: "success", address: @address)
    @processor.create_shipment(idempotency_key: key, address: address, parcel: @parcel, scenario: scenario)
  end

  test "success returns a tracking number" do
    result = create
    assert result.tracking_number.start_with?("STUB")
    assert_includes Shipping::StubProcessor::CARRIERS, result.carrier
    assert_not result.duplicate
  end

  test "same key and payload always returns the same tracking number and counts calls" do
    first = create("same")
    second = create("same")
    assert_equal first.tracking_number, second.tracking_number
    assert_equal 2, StubShippingRecord.find_by!(idempotency_key: "same").call_count
  end

  test "same key with a different payload raises IdempotencyConflictError" do
    create("k1")
    assert_raises(Shipping::IdempotencyConflictError) { create("k1", address: @address.merge(line1: "2 Other St")) }
  end

  test "timeout always times out" do
    3.times { assert_raises(Shipping::TimeoutError) { create("t", scenario: "timeout") } }
    assert_nil StubShippingRecord.find_by!(idempotency_key: "t").tracking_number
  end

  test "timeout_after_commit records the label, then a retry returns it" do
    assert_raises(Shipping::TimeoutError) { create("lost", scenario: "timeout_after_commit") }
    tracking = StubShippingRecord.find_by!(idempotency_key: "lost").tracking_number
    assert tracking.present?
    assert_equal tracking, create("lost", scenario: "timeout_after_commit").tracking_number
    assert_equal 1, StubShippingRecord.where(idempotency_key: "lost").count
  end

  test "flaky:N fails N times then succeeds" do
    2.times { assert_raises(Shipping::TransientError) { create("f", scenario: "flaky:2") } }
    assert create("f", scenario: "flaky:2").tracking_number
  end

  test "permanent_failure raises PermanentError" do
    error = assert_raises(Shipping::PermanentError) { create(scenario: "permanent_failure") }
    assert_match "invalid_address", error.message
  end

  test "duplicate returns the existing label flagged as duplicate" do
    result = create("d", scenario: "duplicate")
    assert result.duplicate
    assert_equal result.tracking_number, create("d", scenario: "duplicate").tracking_number
  end

  test "slow sleeps for the configured time then succeeds; latency applies to every call" do
    with_config(:shipping_stub, :slow_ms, 1) do
      with_config(:shipping_stub, :latency_ms, 1) do
        assert create(scenario: "slow").tracking_number
      end
    end
  end

  test "the global scenario is used when none is given" do
    with_config(:shipping_stub, :scenario, "permanent_failure") do
      assert_raises(Shipping::PermanentError) do
        @processor.create_shipment(idempotency_key: "g", address: @address, parcel: @parcel)
      end
    end
  end
end
