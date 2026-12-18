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

  test "refund keeps a shipment that already has a label" do
    order = create_paid_order
    order.shipment.request!
    order.shipment.label_created!(tracking_number: "T-1", carrier: "UPS")
    Orders::Refund.call(order, by: users(:admin), note: "Returned")
    assert_predicate order.shipment.reload, :label_created?
  end
end
