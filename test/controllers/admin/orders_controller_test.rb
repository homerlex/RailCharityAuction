require "test_helper"

class Admin::OrdersControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as(users(:admin)) }

  test "index filters by status; show lists payment attempts" do
    paid = create_paid_order(title: "Paid Thing")
    waiting = create_order(title: "Waiting Thing")
    get admin_orders_path(status: "paid")
    assert_includes response.body, "Paid Thing"
    assert_not_includes response.body, "Waiting Thing"
    get admin_order_path(paid)
    assert_select "td .badge-succeeded"
    assert_includes response.body, paid.payment_reference
    assert waiting
  end

  test "cancel an unpaid order" do
    order = create_order
    post cancel_admin_order_path(order)
    assert_predicate order.reload, :cancelled?
    post cancel_admin_order_path(order)
    assert flash[:alert]
  end

  test "mark refunded requires a note" do
    order = create_paid_order
    post refund_admin_order_path(order), params: { refund_note: "" }
    assert_match "note", flash[:alert]
    post refund_admin_order_path(order), params: { refund_note: "Damaged" }
    assert_predicate order.reload, :refunded?
    assert_equal users(:admin), order.refunded_by
  end

  test "settle a stuck payment by hand" do
    order = create_order
    pay_order(order, card: "4000000000000119")
    order.payment_attempts.last.update!(reconcile_count: 5)
    get admin_order_path(order)
    assert_select ".flash-alert", /still unknown/
    post settle_paid_admin_order_path(order), params: { payment_reference: "ch_by_hand" }
    assert_predicate order.reload, :paid?

    other = create_order
    pay_order(other, card: "4000000000000119")
    post settle_not_charged_admin_order_path(other)
    assert_predicate other.reload, :payment_failed?
    post settle_paid_admin_order_path(other), params: { payment_reference: "x" }
    assert flash[:alert]
  end
end
