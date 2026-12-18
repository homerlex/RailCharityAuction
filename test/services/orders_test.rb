require "test_helper"

class OrdersServicesTest < ActiveSupport::TestCase
  test "cancel only unpaid orders" do
    order = create_order
    Orders::Cancel.call(order)
    assert_predicate order.reload, :cancelled?
    assert_raises(Orders::Cancel::Error) { Orders::Cancel.call(create_paid_order) }
  end

  test "refund requires a note and a paid order, records who did it and cancels an unlabelled shipment" do
    order = create_paid_order
    assert_raises(Orders::Refund::Error) { Orders::Refund.call(order, by: users(:admin), note: "") }
    assert_raises(Orders::Refund::Error) { Orders::Refund.call(create_order, by: users(:admin), note: "x") }

    Orders::Refund.call(order, by: users(:admin), note: "Item broken")
    order.reload
    assert_predicate order, :refunded?
    assert_equal users(:admin), order.refunded_by
    assert order.refunded_at
    assert_predicate order.shipment, :cancelled?
  end

  test "marking delivered after a refund (from a page loaded before it) keeps the refund" do
    order = create_paid_order
    order.shipment.request!
    order.shipment.label_created!(tracking_number: "T-2", carrier: "UPS")
    order.shipment.mark_in_transit!
    # Admin A loads the shipment page, as the controller does (order preloaded).
    stale_shipment = Shipment.includes(:order).find(order.shipment.id)
    assert_predicate stale_shipment.order, :paid?

    Orders::Refund.call(Order.find(order.id), by: users(:admin), note: "Refunded") # admin B
    Shipping::Deliver.call(stale_shipment)

    assert_predicate stale_shipment.reload, :delivered?
    order.reload
    assert_predicate order, :refunded?
    assert order.refunded_at
    assert_not_includes Order.counted_as_raised, order
  end

  test "marking delivered fulfils a paid order" do
    order = create_paid_order
    order.shipment.request!
    order.shipment.label_created!(tracking_number: "T-3", carrier: "UPS")
    order.shipment.mark_in_transit!
    Shipping::Deliver.call(order.shipment)
    assert_predicate order.reload, :fulfilled?
  end

  test "refund cancels a requested or failed shipment that has no label" do
    requested = create_requested_shipment
    Orders::Refund.call(requested.order, by: users(:admin), note: "Refunded")
    assert_predicate requested.reload, :cancelled?

    failed = create_requested_shipment
    failed.mark_failed!(message: "invalid_address", kind: :permanent)
    Orders::Refund.call(failed.order, by: users(:admin), note: "Refunded")
    assert_predicate failed.reload, :cancelled?
  end

  test "refund checks the shipment's current state, not the copy the order loaded" do
    order = create_paid_order
    order.shipment.request!
    stale_order = Order.includes(:shipment).find(order.id) # shipment loaded as requested, no label
    Shipment.find(order.shipment.id).label_created!(tracking_number: "T-4", carrier: "UPS")

    Orders::Refund.call(stale_order, by: users(:admin), note: "Refunded")
    assert_predicate order.reload, :refunded?
    assert_predicate order.shipment, :label_created?
  end

  test "refund keeps a shipment that already has a label" do
    order = create_paid_order
    order.shipment.request!
    order.shipment.label_created!(tracking_number: "T-1", carrier: "UPS")
    Orders::Refund.call(order, by: users(:admin), note: "Returned")
    assert_predicate order.shipment.reload, :label_created?
  end
end
