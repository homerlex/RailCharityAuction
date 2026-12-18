require "test_helper"

class ShipmentTest < ActiveSupport::TestCase
  setup { @shipment = create_paid_order.shipment }

  test "is created pending with a generation-1 key" do
    assert_predicate @shipment, :pending?
    assert_equal "shipment-#{@shipment.id}-g1", @shipment.idempotency_key
    assert_equal 1, @shipment.key_generation
  end

  test "status CHECK constraint and transitions" do
    assert_check_violation { @shipment.update_column(:status, "lost") }
    @shipment.reload
    assert_raises(StateMachine::InvalidTransition) { Shipping::Deliver.call(@shipment) }
    @shipment.request!
    @shipment.label_created!(tracking_number: "T1", carrier: "UPS")
    @shipment.mark_in_transit!
    Shipping::Deliver.call(@shipment)
    assert_predicate @shipment.order.reload, :fulfilled?
    assert @shipment.delivered_at
  end

  test "tracking numbers are unique" do
    other = create_paid_order.shipment
    @shipment.update_column(:tracking_number, "SAME")
    assert_unique_violation { other.update_column(:tracking_number, "SAME") }
  end

  test "record_attempt! counts calls and logs the key used" do
    @shipment.request!
    attempt = @shipment.record_attempt!
    assert_equal 1, @shipment.reload.attempts_count
    assert_equal 1, attempt.attempt_number
    assert_equal @shipment.idempotency_key, attempt.idempotency_key
    assert @shipment.last_attempted_at
  end

  test "record_attempt! saves the request payload the first time the key is used, then keeps it" do
    @shipment.request!
    assert_nil @shipment.request_payload
    @shipment.record_attempt!
    payload = @shipment.reload.request_payload
    assert_equal @shipment.order.ship_line1, payload.dig("address", "line1")
    assert_equal Rails.configuration.x.shipping.default_parcel.stringify_keys, payload["parcel"]

    @shipment.order.update_columns(ship_line1: "Changed behind its back")
    with_config(:shipping, :default_parcel, { weight_grams: 9 }) { @shipment.record_attempt! }
    assert_equal payload, @shipment.reload.request_payload
  end

  test "record_attempt! logs nothing unless the shipment is requested without a label" do
    assert_nil @shipment.record_attempt!
    @shipment.request!
    @shipment.transition_to!(:cancelled)
    assert_nil @shipment.record_attempt!
    assert_equal 0, @shipment.reload.attempts_count
    assert_empty @shipment.attempts
  end

  test "stuck scope uses requested_at or last_attempted_at against the cutoff" do
    @shipment.request!(at: 1.hour.ago)
    assert_includes Shipment.stuck, @shipment
    @shipment.update!(last_attempted_at: 5.minutes.ago)
    assert_not_includes Shipment.stuck, @shipment
  end

  test "scenario: per shipment, then global config; validated" do
    assert_equal "success", @shipment.effective_scenario
    @shipment.update!(simulate_scenario: "flaky:2")
    assert_equal "flaky:2", @shipment.effective_scenario
    assert_not @shipment.update(simulate_scenario: "explode")
  end
end
