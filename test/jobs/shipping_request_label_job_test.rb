require "test_helper"

class ShippingRequestLabelJobTest < ActiveJob::TestCase
  def run_job(shipment)
    perform_enqueued_jobs { Shipping::RequestLabelJob.perform_later(shipment.id) }
    shipment.reload
  end

  def assert_delivered(subject, to:)
    mail = ActionMailer::Base.deliveries.find { |m| m.subject.match?(subject) }
    assert mail, "expected an email matching #{subject.inspect}"
    assert_includes mail.to, to
  end

  def outcomes(shipment) = shipment.attempts.reload.map(&:outcome)
  def remote(shipment) = StubShippingRecord.where(idempotency_key: shipment.idempotency_key)

  test "declares an explicit concurrency limit duration" do
    assert_equal 15.minutes, Shipping::RequestLabelJob.concurrency_duration
    assert_equal 1, Shipping::RequestLabelJob.concurrency_limit
  end

  test "success: label created on attempt 1 and the winner is emailed" do
    shipment = create_requested_shipment(scenario: "success")
    run_job(shipment)
    assert_delivered(/ready to ship/, to: shipment.order.user.email_address)
    assert_predicate shipment, :label_created?
    assert shipment.tracking_number
    assert_equal 1, shipment.attempts_count
    assert_equal %w[success], outcomes(shipment)
    assert_equal 1, remote(shipment).sole.call_count
    attempt = shipment.attempts.first
    assert attempt.duration_ms
    assert_equal shipment.idempotency_key, attempt.idempotency_key
  end

  test "slow still succeeds" do
    shipment = create_requested_shipment(scenario: "slow")
    with_config(:shipping_stub, :slow_ms, 1) { run_job(shipment) }
    assert_predicate shipment, :label_created?
  end

  test "timeout_after_commit: one remote record, tracking stored, attempts [timeout, success]" do
    shipment = create_requested_shipment(scenario: "timeout_after_commit")
    run_job(shipment)
    assert_predicate shipment, :label_created?
    assert_equal %w[timeout success], outcomes(shipment)
    assert_equal 1, remote(shipment).count
    assert_equal remote(shipment).sole.tracking_number, shipment.tracking_number
    assert_equal 2, remote(shipment).sole.call_count
    assert_equal 2, shipment.attempts_count
  end

  test "flaky:2: attempts [transient_error, transient_error, success]" do
    shipment = create_requested_shipment(scenario: "flaky:2")
    run_job(shipment)
    assert_predicate shipment, :label_created?
    assert_equal %w[transient_error transient_error success], outcomes(shipment)
    assert_equal 3, remote(shipment).sole.call_count
  end

  test "timeout: five timeout attempts, then failed and admins alerted" do
    shipment = create_requested_shipment(scenario: "timeout")
    run_job(shipment)
    assert_delivered(/failed \(retries exhausted\)/, to: users(:admin).email_address)
    assert_predicate shipment, :failed?
    assert_equal %w[timeout] * 5, outcomes(shipment)
    assert_equal 5, shipment.attempts_count
    assert_predicate shipment, :last_error_timeout?
  end

  test "permanent_failure: a single permanent_error attempt, no retry" do
    shipment = create_requested_shipment(scenario: "permanent_failure")
    run_job(shipment)
    assert_delivered(/failed \(permanent\)/, to: users(:admin).email_address)
    assert_predicate shipment, :failed?
    assert_equal %w[permanent_error], outcomes(shipment)
    assert_predicate shipment, :last_error_permanent?
  end

  test "duplicate is treated as success with the duplicate outcome" do
    shipment = create_requested_shipment(scenario: "duplicate")
    run_job(shipment)
    assert_predicate shipment, :label_created?
    assert_equal %w[duplicate], outcomes(shipment)
  end

  test "running twice for an already labelled shipment makes no processor call" do
    shipment = create_requested_shipment
    run_job(shipment)
    assert_no_difference -> { remote(shipment).sole.call_count } do
      Shipping::RequestLabelJob.perform_now(shipment.id)
    end
    assert_equal 1, shipment.reload.attempts_count
  end

  test "a shipment that isn't requested is ignored, a missing one is discarded" do
    shipment = create_paid_order.shipment
    Shipping::RequestLabelJob.perform_now(shipment.id)
    assert_equal 0, shipment.reload.attempts_count
    assert_nothing_raised { Shipping::RequestLabelJob.perform_now(-1) }
  end

  test "retry after retries ran out keeps the key and recovers the label from the lost response" do
    shipment = create_requested_shipment(scenario: "timeout_after_commit")
    # The first call writes the label remotely and loses the response; then the provider is down
    # for the remaining retries.
    flaky_provider = Class.new(Shipping::StubProcessor) do
      def create_shipment(**kwargs)
        @calls = (@calls || 0) + 1
        @calls == 1 ? super : raise(Shipping::TimeoutError, "down")
      end
    end
    previous = Rails.configuration.x.shipping_processor
    Rails.configuration.x.shipping_processor = flaky_provider.new
    run_job(shipment)
    Rails.configuration.x.shipping_processor = previous
    assert_predicate shipment, :failed?
    lost_tracking = remote(shipment).sole.tracking_number

    Shipping::Request.retry(shipment)
    assert_equal "shipment-#{shipment.id}-g1", shipment.reload.idempotency_key
    run_job(shipment)
    assert_predicate shipment, :label_created?
    assert_equal lost_tracking, shipment.tracking_number
    assert_equal 1, StubShippingRecord.where("idempotency_key LIKE ?", "shipment-#{shipment.id}-%").count
  end

  test "retry after a permanent failure with an edited address uses generation 2 and succeeds" do
    shipment = create_requested_shipment(scenario: "permanent_failure")
    run_job(shipment)
    assert_predicate shipment, :failed?

    travel 1.minute do
      Shipping::UpdateAddress.call(shipment, ship_line1: "99 Corrected Rd")
      shipment.update!(simulate_scenario: "success")
      Shipping::Request.retry(shipment)
      assert_equal 2, shipment.reload.key_generation
      run_job(shipment)
    end
    assert_predicate shipment, :label_created?
    assert_equal %w[permanent_error success], outcomes(shipment)
    assert_equal %W[shipment-#{shipment.id}-g1 shipment-#{shipment.id}-g2], shipment.attempts.map(&:idempotency_key)
    assert_equal 2, StubShippingRecord.where("idempotency_key LIKE ?", "shipment-#{shipment.id}-%").count
    assert_equal "99 Corrected Rd", shipment.request_payload.dig("address", "line1"), "the new key carries the new address"
  end

  # A request with a different payload already sits at the provider under this shipment's key.
  def plant_conflicting_remote_record(shipment)
    StubShippingRecord.create!(idempotency_key: shipment.idempotency_key, request_fingerprint: "an earlier, different request")
  end

  test "an idempotency conflict needs an admin: plain retry conflicts again, a new key succeeds" do
    shipment = create_requested_shipment(scenario: "success")
    plant_conflicting_remote_record(shipment)
    run_job(shipment)
    assert_predicate shipment, :failed?
    assert_predicate shipment, :idempotency_conflict?
    assert_not shipment.rotate_key_for_retry?

    Shipping::Request.retry(shipment)
    run_job(shipment)
    assert_equal %w[idempotency_conflict idempotency_conflict], outcomes(shipment)
    assert_equal 1, shipment.key_generation

    Shipping::Request.retry(shipment, new_key: true)
    assert_equal 2, shipment.reload.key_generation
    assert_nil shipment.request_payload
    run_job(shipment)
    assert_predicate shipment, :label_created?
    assert_equal %W[shipment-#{shipment.id}-g1 shipment-#{shipment.id}-g1 shipment-#{shipment.id}-g2],
                 shipment.attempts.map(&:idempotency_key)
  end

  test "a new key is refused unless the last failure was an idempotency conflict" do
    shipment = create_requested_shipment(scenario: "permanent_failure")
    run_job(shipment)
    assert_predicate shipment, :failed?
    assert_not shipment.idempotency_conflict?
    assert_raises(StateMachine::InvalidTransition) { Shipping::Request.retry(shipment, new_key: true) }
    assert_equal 1, shipment.reload.key_generation
  end

  test "a parcel setting changed between retries doesn't reach the provider under the old key" do
    shipment = create_requested_shipment(scenario: "timeout")
    run_job(shipment)
    assert_predicate shipment, :failed?
    original_parcel = shipment.request_payload["parcel"]

    bigger = Rails.configuration.x.shipping.default_parcel.merge(weight_grams: 5_000)
    with_config(:shipping, :default_parcel, bigger) do
      shipment.update!(simulate_scenario: "success")
      Shipping::Request.retry(shipment)
      run_job(shipment)
    end
    assert_predicate shipment, :label_created?
    assert_not_includes outcomes(shipment), "idempotency_conflict"
    assert_equal original_parcel, shipment.request_payload["parcel"]
    assert_equal 1, remote(shipment).count
  end

  test "permanent failure retried without an address edit keeps the key and fails again" do
    shipment = create_requested_shipment(scenario: "permanent_failure")
    run_job(shipment)
    Shipping::Request.retry(shipment)
    run_job(shipment)
    assert_equal 1, shipment.key_generation
    assert_equal %w[permanent_error permanent_error], outcomes(shipment)
  end

  test "refund before the queued job runs: shipment cancelled, no processor call, no label" do
    shipment = create_requested_shipment(scenario: "success")
    Orders::Refund.call(shipment.order, by: users(:admin), note: "Refunded")
    assert_predicate shipment.reload, :cancelled?

    assert_no_emails { run_job(shipment) }
    assert_predicate shipment, :cancelled?
    assert_nil shipment.tracking_number
    assert_equal 0, shipment.attempts_count
    assert_empty remote(shipment)
  end

  test "refund while the processor call is in flight: label kept on the cancelled shipment, admins alerted" do
    shipment = create_requested_shipment(scenario: "success")
    refund_mid_call = Class.new(Shipping::StubProcessor) do
      define_method(:create_shipment) do |**args|
        Orders::Refund.call(Order.find(shipment.order_id), by: User.find_by!(role: "admin"), note: "Refunded")
        super(**args)
      end
    end
    previous = Rails.configuration.x.shipping_processor
    Rails.configuration.x.shipping_processor = refund_mid_call.new
    run_job(shipment)

    assert_predicate shipment, :cancelled?
    assert_predicate shipment, :label_after_cancellation?
    assert_equal remote(shipment).sole.tracking_number, shipment.tracking_number
    assert_predicate shipment.order.reload, :refunded?
    assert_equal %w[success], outcomes(shipment)
    assert_delivered(/label created after cancellation/, to: users(:admin).email_address)
    title = shipment.order.listing.title
    assert_not ActionMailer::Base.deliveries.any? { |m| m.subject == "Your item is ready to ship: #{title}" },
               "the winner isn't told it ships"
  ensure
    Rails.configuration.x.shipping_processor = previous
  end

  test "retries ran out on timeouts: the address stays locked and a same-key retry recovers the label" do
    shipment = create_requested_shipment(scenario: "timeout")
    run_job(shipment)
    assert_predicate shipment, :failed?
    assert_predicate shipment, :last_error_timeout?
    assert_raises(StateMachine::InvalidTransition) { Shipping::UpdateAddress.call(shipment, ship_line1: "99 Corrected Rd") }

    shipment.update!(simulate_scenario: "success")
    Shipping::Request.retry(shipment)
    run_job(shipment)
    assert_predicate shipment, :label_created?
    assert_equal 1, shipment.key_generation
    assert_equal remote(shipment).sole.tracking_number, shipment.tracking_number
    assert_not_includes outcomes(shipment), "idempotency_conflict"
  end
end
