require "test_helper"

class PaymentsReconcileTest < ActiveSupport::TestCase
  setup { @order = create_order(winner: users(:alice)) }

  test "timeout after charge: reconcile finds the charge, order paid, shipment created, exactly one remote charge" do
    pay_order(@order, card: "4000000000000259")
    attempt = @order.payment_attempts.sole
    assert_predicate attempt, :unknown?

    assert_enqueued_email_with(PaymentMailer, :receipt, args: [ @order ]) do
      perform_enqueued_jobs(only: Payments::ReconcileJob)
    end
    assert_predicate attempt.reload, :succeeded?
    assert_predicate @order.reload, :paid?
    assert @order.shipment
    assert_equal 1, StubPaymentCharge.where(idempotency_key: attempt.idempotency_key).count
  end

  test "timeout before charge: not found, attempt not_charged, order payment_failed, email sent" do
    pay_order(@order, card: "4000000000000119")
    attempt = @order.payment_attempts.sole
    assert_enqueued_email_with(PaymentMailer, :failed, args: [ @order ]) do
      perform_enqueued_jobs(only: Payments::ReconcileJob)
    end
    assert_predicate attempt.reload, :not_charged?
    assert_predicate @order.reload, :payment_failed?
    assert pay_order(@order).succeeded?, "the winner can pay again"
  end

  test "a declined charge found by reconcile is not charged" do
    pay_order(@order, card: "4000000000000119")
    attempt = @order.payment_attempts.sole
    StubPaymentCharge.create!(idempotency_key: attempt.idempotency_key, request_fingerprint: "x", outcome: "declined",
                              error_code: "card_declined", amount_cents: 1)
    assert_equal :not_charged, Payments::Reconcile.call(attempt)
  end

  test "gateway keeps timing out: retries with backoff, alerts admins at the limit, then stops" do
    pay_order(@order, card: "4000000000000119")
    attempt = @order.payment_attempts.sole
    gateway = Object.new
    def gateway.fetch_charge(**) = raise(Payments::TimeoutError, "still down")

    limit = Rails.configuration.x.payments.reconcile_limit
    (limit - 1).times { assert_equal :retry, Payments::Reconcile.call(attempt, gateway: gateway) }
    assert_enqueued_email_with(AdminMailer, :payment_unresolved, args: [ @order ]) do
      assert_equal :gave_up, Payments::Reconcile.call(attempt, gateway: gateway)
    end
    assert_equal limit, attempt.reload.reconcile_count
    assert_predicate @order.reload, :payment_pending?
    assert @order.needs_payment_attention?
  end

  test "job retries with backoff while the gateway times out" do
    pay_order(@order, card: "4000000000000119")
    attempt = @order.payment_attempts.sole
    clear_enqueued_jobs
    down = Class.new(Payments::StubGateway) { def fetch_charge(**) = raise(Payments::TimeoutError, "down") }.new
    previous = Rails.configuration.x.payment_gateway
    Rails.configuration.x.payment_gateway = down
    assert_enqueued_with(job: Payments::ReconcileJob, args: [ attempt.id ]) do
      Payments::ReconcileJob.perform_now(attempt.id)
    end
    assert_equal 1, attempt.reload.reconcile_count
  ensure
    Rails.configuration.x.payment_gateway = previous
  end

  test "an already settled attempt is skipped" do
    pay_order(@order)
    attempt = @order.payment_attempts.sole
    assert_equal :skipped, Payments::Reconcile.call(attempt)
    assert_nothing_raised { Payments::ReconcileJob.perform_now(attempt.id) }
  end

  test "sweep re-enqueues old unknown attempts under the limit" do
    pay_order(@order, card: "4000000000000119")
    attempt = @order.payment_attempts.sole
    clear_enqueued_jobs
    Payments::SweepUnknownJob.perform_now
    assert_no_enqueued_jobs(only: Payments::ReconcileJob)

    travel 16.minutes do
      assert_enqueued_with(job: Payments::ReconcileJob, args: [ attempt.id ]) { Payments::SweepUnknownJob.perform_now }
      attempt.update_column(:reconcile_count, Rails.configuration.x.payments.reconcile_limit)
      clear_enqueued_jobs
      Payments::SweepUnknownJob.perform_now
      assert_no_enqueued_jobs(only: Payments::ReconcileJob)
    end
  end

  # Stands in for the process dying around the gateway call: the error isn't one Charge handles,
  # so nothing is recorded and the attempt is left `pending`.
  class ProcessKilled < StandardError; end

  def pay_and_die(order, charge_first:, card: "4242424242424242")
    gateway = Class.new(Payments::StubGateway) do
      define_method(:charge) do |**args|
        super(**args) if charge_first
        raise ProcessKilled, "killed"
      end
    end.new
    assert_raises(ProcessKilled) do
      Payments::Charge.call(order: order, source_token: card, form_token: SecureRandom.uuid,
                            address: FactoryHelper::ADDRESS, gateway: gateway)
    end
    order.payment_attempts.sole.tap { |attempt| assert_predicate attempt, :pending? }
  end

  test "interrupted after the gateway charged: the sweep reconciles it to paid, with one remote charge" do
    attempt = pay_and_die(@order, charge_first: true)
    assert_predicate @order.reload, :payment_pending?

    travel 16.minutes do
      Payments::SweepUnknownJob.perform_now
      assert_predicate attempt.reload, :unknown?
      assert_match(/interrupted/, attempt.error_message)
      perform_enqueued_jobs(only: Payments::ReconcileJob)
    end
    assert_predicate attempt.reload, :succeeded?
    assert_predicate @order.reload, :paid?
    assert_equal 1, StubPaymentCharge.where(idempotency_key: attempt.idempotency_key).count
  end

  test "interrupted before the gateway charged: the sweep marks it not charged and the winner can pay again" do
    attempt = pay_and_die(@order, charge_first: false)

    travel 16.minutes do
      Payments::SweepUnknownJob.perform_now
      perform_enqueued_jobs(only: Payments::ReconcileJob)
    end
    assert_predicate attempt.reload, :not_charged?
    assert_predicate @order.reload, :payment_failed?
    assert pay_order(@order).succeeded?
  end

  test "the sweep leaves a recent pending attempt alone (its call may still be running)" do
    attempt = pay_and_die(@order, charge_first: true)
    clear_enqueued_jobs
    travel 5.minutes do
      Payments::SweepUnknownJob.perform_now
    end
    assert_predicate attempt.reload, :pending?
    assert_no_enqueued_jobs(only: Payments::ReconcileJob)
  end

  test "manual settle works on an interrupted attempt, but not on one that may still be running" do
    attempt = pay_and_die(@order, charge_first: true)
    assert_raises(Payments::ManualSettle::Error) { Payments::ManualSettle.mark_paid(@order.reload, reference: "ch_x") }
    assert_predicate attempt.reload, :pending?

    travel 16.minutes do
      Payments::ManualSettle.mark_paid(@order.reload, reference: "ch_manual_2")
    end
    assert_predicate attempt.reload, :succeeded?
    assert_predicate @order.reload, :paid?
  end

  test "manual settle: mark paid with a reference, or mark not charged" do
    pay_order(@order, card: "4000000000000119")
    assert_raises(Payments::ManualSettle::Error) { Payments::ManualSettle.mark_paid(@order, reference: " ") }
    Payments::ManualSettle.mark_paid(@order, reference: "ch_manual_1")
    assert_predicate @order.reload, :paid?
    assert_equal "ch_manual_1", @order.payment_reference

    other = create_order(winner: users(:bob))
    pay_order(other, card: "4000000000000119")
    Payments::ManualSettle.mark_not_charged(other)
    assert_predicate other.reload, :payment_failed?
    assert_raises(Payments::ManualSettle::Error) { Payments::ManualSettle.mark_not_charged(other) }
  end
end
