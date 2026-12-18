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
    assert_raises(StateMachine::InvalidTransition) { @shipment.mark_delivered! }
    @shipment.request!
    @shipment.label_created!(tracking_number: "T1", carrier: "UPS")
    @shipment.mark_in_transit!
    @shipment.mark_delivered!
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

  test "record_attempt! logs nothing unless the shipment is requested without a label" do
    assert_nil @shipment.record_attempt!
    @shipment.request!
    @shipment.transition_to!(:cancelled)
    assert_nil @shipment.record_attempt!
    assert_equal 0, @shipment.reload.attempts_count
    assert_empty @shipment.attempts
  end

  test "retry keeps the key after timeouts" do
    @shipment.request!
    @shipment.record_attempt!
    @shipment.mark_failed!(message: "timed out", kind: :timeout)
    @shipment.retry!
    assert_predicate @shipment, :requested?
    assert_equal "shipment-#{@shipment.id}-g1", @shipment.idempotency_key
  end

  test "retry rotates the key only after a permanent failure plus an address edit" do
    @shipment.request!
    @shipment.record_attempt!
    @shipment.mark_failed!(message: "invalid_address", kind: :permanent)
    assert_not @shipment.rotate_key_for_retry?

    travel 1.minute do
      @shipment.update_address!(ship_line1: "2 Fixed Ave")
    end
    assert @shipment.rotate_key_for_retry?
    @shipment.retry!
    assert_equal 2, @shipment.key_generation
    assert_equal "shipment-#{@shipment.id}-g2", @shipment.idempotency_key
  end

  test "retry is only allowed for failed shipments" do
    assert_raises(StateMachine::InvalidTransition) { @shipment.retry! }
  end

  test "address can only be edited while pending or failed, and must stay valid" do
    @shipment.update_address!(ship_city: "Shelbyville")
    assert_equal "Shelbyville", @shipment.order.reload.ship_city
    assert_raises(ActiveRecord::RecordInvalid) { @shipment.update_address!(ship_country: "FR") }
    @shipment.request!
    assert_raises(StateMachine::InvalidTransition) { @shipment.update_address!(ship_city: "Nope") }
  end

  test "after a timeout, transient or stuck failure the address is locked; after a permanent one it can change" do
    @shipment.request!
    @shipment.record_attempt!
    %i[timeout transient stuck].each do |kind|
      @shipment.update_columns(status: "failed", last_error_kind: kind.to_s)
      assert_not @shipment.reload.address_editable?, kind
      assert_raises(StateMachine::InvalidTransition) { @shipment.update_address!(ship_line1: "Changed") }
    end
    assert_not_equal "Changed", @shipment.order.reload.ship_line1

    @shipment.update_columns(last_error_kind: "permanent")
    @shipment.reload.update_address!(ship_line1: "Changed")
    assert_equal "Changed", @shipment.order.reload.ship_line1
  end

  test "an invalid address leaves the order clean, so a corrected one can be saved next" do
    assert_raises(ActiveRecord::RecordInvalid) { @shipment.update_address!(ship_country: "FR") }
    @shipment.update_address!(ship_city: "Ogdenville")
    assert_equal "Ogdenville", @shipment.order.reload.ship_city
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
