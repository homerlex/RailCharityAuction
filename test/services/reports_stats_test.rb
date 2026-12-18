require "test_helper"

class ReportsStatsTest < ActiveSupport::TestCase
  FIGURES = %i[raised_cents active_listings ending_within_24h awaiting_payment payment_pending
               payments_needing_attention pending_payments awaiting_shipment failed_shipments].freeze

  def snapshot = FIGURES.index_with { |figure| Reports::Stats.new.public_send(figure) }

  test "each figure counts what the dashboard and the API describe" do
    before = snapshot

    create_order                                              # won, not paid
    paid = create_paid_order(amount_cents: 3_000)             # raised; shipment pending
    refunded = create_paid_order(amount_cents: 5_000)
    Orders::Refund.call(refunded, by: users(:admin), note: "Refunded") # not raised; shipment cancelled
    failed = create_requested_shipment
    failed.mark_failed!(message: "invalid_address", kind: :permanent)
    stuck_payment = create_order
    pay_order(stuck_payment, card: "4000000000000119")         # timeout: payment_pending, unknown attempt
    unresolved = create_order
    pay_order(unresolved, card: "4000000000000119")
    unresolved.payment_attempts.sole.update_column(:reconcile_count, Rails.configuration.x.payments.reconcile_limit)
    create_listing(ends_at: 2.hours.from_now)                  # open, ending within 24h
    create_listing(ends_at: 3.days.from_now)                   # open

    after = snapshot
    delta = FIGURES.index_with { |figure| after[figure] - before[figure] }

    assert_equal paid.total_cents + failed.order.total_cents, delta[:raised_cents]
    # create_order/create_paid_order listings close as sold, so only the two new open listings count.
    assert_equal 2, delta[:active_listings]
    assert_equal 1, delta[:ending_within_24h]
    assert_equal 1, delta[:awaiting_payment]
    assert_equal 2, delta[:payment_pending]
    assert_equal 1, delta[:payments_needing_attention]
    assert_equal 3, delta[:pending_payments]
    assert_equal 1, delta[:awaiting_shipment]
    assert_equal 1, delta[:failed_shipments]
  end

  test "needing_payment_attention matches Order#needs_payment_attention?" do
    order = create_order
    pay_order(order, card: "4000000000000119")
    assert_not order.needs_payment_attention?
    assert_not_includes Order.needing_payment_attention, order

    order.payment_attempts.sole.update_column(:reconcile_count, Rails.configuration.x.payments.reconcile_limit)
    assert order.needs_payment_attention?
    assert_includes Order.needing_payment_attention, order
  end
end
