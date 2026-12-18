require "test_helper"

class OrderTest < ActiveSupport::TestCase
  setup { @order = create_order(winner: users(:alice), amount_cents: 2_500) }

  test "total is amount plus flat shipping, enforced by the database" do
    assert_equal 2_500 + Rails.configuration.x.shipping.flat_rate_cents, @order.total_cents
    assert_check_violation { @order.update_column(:total_cents, 1) }
  end

  test "status CHECK constraint" do
    assert_check_violation { @order.update_column(:status, "shipped") }
  end

  test "transitions raise when not allowed" do
    assert_raises(StateMachine::InvalidTransition) { @order.transition_to!(:paid) }
    assert_raises(StateMachine::InvalidTransition) { @order.transition_to!(:refunded) }
    @order.transition_to!(:cancelled)
    assert_raises(StateMachine::InvalidTransition) { @order.transition_to!(:payment_pending) }
  end

  test "transitions check the status in the database, not a stale copy" do
    @order.transition_to!(:cancelled)
    stale = Order.find(@order.id)
    stale.status = "awaiting_payment"
    stale.clear_changes_information # what a copy loaded before the cancel would hold

    assert_raises(StateMachine::InvalidTransition) { stale.transition_to!(:payment_pending) }
    assert_predicate @order.reload, :cancelled?
  end

  test "checkout validation requires an address in an allowed country" do
    @order.assign_attributes(FactoryHelper::ADDRESS.merge(ship_country: "CA"))
    assert_not @order.valid?(:checkout)
    assert_match(/country we ship to/, @order.errors.full_messages.join)
    @order.ship_country = "US"
    assert @order.valid?(:checkout)
  end

  test "a listing can only have one order" do
    assert_unique_violation do
      Order.create!(listing: @order.listing, user: users(:bob), amount_cents: 100, shipping_cents: 0)
    end
  end

  test "payable? and processor_address" do
    assert @order.payable?
    @order.assign_attributes(FactoryHelper::ADDRESS)
    assert_equal "Springfield", @order.processor_address[:city]
  end
end
