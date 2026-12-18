require "test_helper"

class ShippingReconcileJobTest < ActiveJob::TestCase
  test "re-enqueues only shipments stuck past the cutoff and counts it" do
    stuck = create_requested_shipment
    stuck.update_columns(requested_at: 45.minutes.ago)
    retrying = create_requested_shipment
    retrying.update_columns(requested_at: 45.minutes.ago, last_attempted_at: 2.minutes.ago)
    fresh = create_requested_shipment

    Shipping::ReconcileJob.perform_now
    assert_enqueued_with(job: Shipping::RequestLabelJob, args: [ stuck.id ])
    enqueued = enqueued_jobs.select { |j| j["job_class"] == "Shipping::RequestLabelJob" }.map { |j| j["arguments"].first }
    assert_equal [ stuck.id ], enqueued
    assert_equal 1, stuck.reload.reconcile_count
    assert_equal 0, retrying.reload.reconcile_count
    assert_equal 0, fresh.reload.reconcile_count
  end

  test "marks failed at the reconcile cap and alerts admins" do
    stuck = create_requested_shipment
    stuck.update_columns(requested_at: 2.hours.ago, reconcile_count: 3)
    assert_enqueued_email_with(AdminMailer, :shipment_failed, args: [ stuck, "stuck" ]) do
      Shipping::ReconcileJob.perform_now
    end
    stuck.reload
    assert_predicate stuck, :failed?
    assert_equal "stuck, reconcile limit reached", stuck.last_error
    assert_predicate stuck, :last_error_stuck?
  end

  test "mark failed is a no-op unless the shipment is requested" do
    shipment = create_paid_order.shipment
    assert_not Shipping::MarkFailed.call(shipment.id, "x", kind: :permanent)
    assert_nil Shipping::MarkFailed.call(-1, "x", kind: :permanent)
  end

  test "a shipment whose label arrived after the query is left alone" do
    shipment = create_requested_shipment
    shipment.update_columns(requested_at: 45.minutes.ago, reconcile_count: 3)
    cutoff = 30.minutes.ago
    stale = Shipment.stuck(cutoff).find(shipment.id) # what the sweep's query loaded
    Shipment.find(shipment.id).label_created!(tracking_number: "LATE-OK", carrier: "UPS")

    clear_enqueued_jobs
    assert_no_enqueued_jobs do
      Shipping::ReconcileJob.new.send(:reconcile, stale, cutoff)
    end
    shipment.reload
    assert_predicate shipment, :label_created?
    assert_equal 3, shipment.reconcile_count
  end
end
