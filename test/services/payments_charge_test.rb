require "test_helper"

class PaymentsChargeTest < ActiveSupport::TestCase
  setup do
    @order = create_order(winner: users(:alice))
    Payments::StubGateway.calls = 0
  end

  def charge(card, form_token: SecureRandom.uuid, address: FactoryHelper::ADDRESS)
    Payments::Charge.call(order: @order, source_token: card, form_token: form_token, address: address)
  end

  test "success: order paid, shipment created pending, receipt sent, address snapshotted" do
    result = nil
    assert_enqueued_email_with(PaymentMailer, :receipt, args: [ @order ]) { result = charge("4242424242424242") }
    assert result.succeeded?
    @order.reload
    assert_predicate @order, :paid?
    assert @order.paid_at
    assert @order.payment_reference.start_with?("ch_stub_")
    assert_equal "1 Main St", @order.ship_line1
    assert_predicate @order.shipment, :pending?
    attempt = @order.payment_attempts.sole
    assert_predicate attempt, :succeeded?
    assert_equal @order.total_cents, attempt.amount_cents
    assert_match(/\Aorder-#{@order.id}-/, attempt.idempotency_key)
    assert_equal PaymentAttempt.fingerprint("4242424242424242"), attempt.source_fingerprint
  end

  test "auto_request_shipment requests the shipment right away" do
    with_config(:shipping, :auto_request_shipment, true) do
      assert_enqueued_with(job: Shipping::RequestLabelJob) { charge("4242424242424242") }
    end
    assert_predicate @order.reload.shipment, :requested?
  end

  test "decline then retry with a different card succeeds with a new key" do
    result = charge("4000000000000002")
    assert_equal :declined, result.status
    assert_predicate @order.reload, :payment_failed?

    assert charge("4242424242424242").succeeded?
    keys = @order.payment_attempts.pluck(:idempotency_key)
    assert_equal 2, keys.uniq.size
    assert_equal %w[declined succeeded], @order.payment_attempts.pluck(:status)
  end

  test "double submit with the same form token makes one gateway call" do
    token = SecureRandom.uuid
    charge("4000000000000002", form_token: token)
    result = charge("4000000000000002", form_token: token)
    assert_equal :declined, result.status
    assert_equal 1, Payments::StubGateway.calls
    assert_equal 1, @order.payment_attempts.count
  end

  test "an already paid order makes no gateway call" do
    charge("4242424242424242")
    result = charge("4242424242424242")
    assert_equal :already_paid, result.status
    assert_equal 1, Payments::StubGateway.calls
  end

  test "timeout before charge: payment_pending, attempt unknown, reconcile job queued, new submits refused" do
    result = nil
    assert_enqueued_with(job: Payments::ReconcileJob) { result = charge("4000000000000119") }
    assert_equal :pending, result.status
    assert_predicate @order.reload, :payment_pending?
    assert_predicate @order.payment_attempts.sole, :unknown?

    again = charge("4242424242424242")
    assert_equal :pending, again.status
    assert_equal 1, Payments::StubGateway.calls
  end

  test "invalid address or missing card is refused before any gateway call" do
    assert_equal :invalid, charge("4242424242424242", address: FactoryHelper::ADDRESS.merge(ship_country: "CA")).status
    assert_equal :invalid, charge("").status
    assert_equal :invalid, charge("4242424242424242", form_token: "").status
    assert_equal 0, Payments::StubGateway.calls
    assert_predicate @order.reload, :awaiting_payment?
  end

  test "cancelled orders can't be paid" do
    Orders::Cancel.call(@order)
    assert_equal :invalid, charge("4242424242424242").status
  end

  test "no gateway call happens inside a transaction" do
    Payments::StubGateway.assert_no_transaction = true
    # Tests run inside a transaction, so measure open transactions relative to the test's own.
    baseline = ActiveRecord::Base.connection.open_transactions
    gateway = Class.new(Payments::StubGateway) do
      define_method(:charge) do |**kwargs|
        raise "gateway called inside a transaction" if ActiveRecord::Base.connection.open_transactions > baseline

        super(**kwargs)
      end
    end
    Payments::StubGateway.assert_no_transaction = false
    result = Payments::Charge.call(order: @order, source_token: "4242424242424242", form_token: SecureRandom.uuid,
                                   address: FactoryHelper::ADDRESS, gateway: gateway.new)
    assert result.succeeded?
  end
end
