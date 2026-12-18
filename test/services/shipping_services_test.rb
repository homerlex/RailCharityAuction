require "test_helper"

# Shipping::Request.retry (key rules, plan §6.5), Shipping::UpdateAddress and Shipping::Deliver.
class ShippingServicesTest < ActiveSupport::TestCase
  setup { @shipment = create_paid_order.shipment }

  test "retry keeps the key after timeouts" do
    @shipment.request!
    @shipment.record_attempt!
    @shipment.mark_failed!(message: "timed out", kind: :timeout)
    Shipping::Request.retry(@shipment)
    assert_predicate @shipment, :requested?
    assert_equal "shipment-#{@shipment.id}-g1", @shipment.idempotency_key
  end

  test "retry rotates the key only after a permanent failure plus an address edit" do
    @shipment.request!
    @shipment.record_attempt!
    @shipment.mark_failed!(message: "invalid_address", kind: :permanent)
    assert_not @shipment.rotate_key_for_retry?

    travel 1.minute do
      Shipping::UpdateAddress.call(@shipment, ship_line1: "2 Fixed Ave")
    end
    assert @shipment.rotate_key_for_retry?
    Shipping::Request.retry(@shipment)
    assert_equal 2, @shipment.key_generation
    assert_equal "shipment-#{@shipment.id}-g2", @shipment.idempotency_key
  end

  test "retry is only allowed for failed shipments" do
    assert_raises(StateMachine::InvalidTransition) { Shipping::Request.retry(@shipment) }
  end

  test "address can be edited while pending, not once requested, and must stay valid" do
    Shipping::UpdateAddress.call(@shipment, ship_city: "Shelbyville")
    assert_equal "Shelbyville", @shipment.order.reload.ship_city
    assert_raises(ActiveRecord::RecordInvalid) { Shipping::UpdateAddress.call(@shipment, ship_country: "FR") }
    @shipment.request!
    assert_raises(StateMachine::InvalidTransition) { Shipping::UpdateAddress.call(@shipment, ship_city: "Nope") }
  end

  test "after a timeout, transient or stuck failure the address is locked; after a permanent one it can change" do
    @shipment.request!
    @shipment.record_attempt!
    %i[timeout transient stuck].each do |kind|
      @shipment.update_columns(status: "failed", last_error_kind: kind.to_s)
      assert_not @shipment.reload.address_editable?, kind
      assert_raises(StateMachine::InvalidTransition) { Shipping::UpdateAddress.call(@shipment, ship_line1: "Changed") }
    end
    assert_not_equal "Changed", @shipment.order.reload.ship_line1

    @shipment.update_columns(last_error_kind: "permanent")
    Shipping::UpdateAddress.call(@shipment.reload, ship_line1: "Changed")
    assert_equal "Changed", @shipment.order.reload.ship_line1
  end

  test "an invalid address leaves the order clean, so a corrected one can be saved next" do
    assert_raises(ActiveRecord::RecordInvalid) { Shipping::UpdateAddress.call(@shipment, ship_country: "FR") }
    Shipping::UpdateAddress.call(@shipment, ship_city: "Ogdenville")
    assert_equal "Ogdenville", @shipment.order.reload.ship_city
  end

  test "retry enqueues the label job" do
    @shipment.request!
    @shipment.mark_failed!(message: "timed out", kind: :timeout)
    assert_enqueued_with(job: Shipping::RequestLabelJob, args: [ @shipment.id ]) { Shipping::Request.retry(@shipment) }
  end

  test "deliver fulfils a paid order and emails the winner" do
    @shipment.request!
    @shipment.label_created!(tracking_number: "T-DEL", carrier: "UPS")
    @shipment.mark_in_transit!
    assert_enqueued_email_with(ShipmentMailer, :delivered, args: [ @shipment ]) { Shipping::Deliver.call(@shipment) }
    assert_predicate @shipment.reload, :delivered?
    assert_predicate @shipment.order.reload, :fulfilled?
  end
end
