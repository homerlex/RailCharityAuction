require "test_helper"

class Admin::ShipmentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:admin))
    @shipment = create_paid_order.shipment
  end

  test "index filters by status" do
    get admin_shipments_path(status: "pending")
    assert_select "#shipment_#{@shipment.id}"
    get admin_shipments_path(status: "failed")
    assert_select "#shipment_#{@shipment.id}", count: 0
  end

  test "request shipment enqueues the label job; the timeline shows each attempt and key" do
    assert_enqueued_with(job: Shipping::RequestLabelJob, args: [ @shipment.id ]) do
      post request_label_admin_shipment_path(@shipment)
    end
    assert_predicate @shipment.reload, :requested?
    perform_enqueued_jobs
    get admin_shipment_path(@shipment)
    assert_select "#shipment-attempts td code", text: @shipment.idempotency_key
    assert_select "#shipment-attempts .badge-success"

    post request_label_admin_shipment_path(@shipment)
    assert flash[:alert]
  end

  test "a label created after cancellation is flagged on the shipment page" do
    @shipment.request!
    @shipment.transition_to!(:cancelled)
    @shipment.update!(tracking_number: "LATE-1", carrier: "UPS")
    get admin_shipment_path(@shipment)
    assert_select ".flash-alert", text: /LATE-1.*Void it with the carrier/m
  end

  test "status transitions: in transit then delivered fulfils the order and emails the winner" do
    @shipment.request!
    @shipment.label_created!(tracking_number: "TRK1", carrier: "UPS")
    post advance_admin_shipment_path(@shipment, to: "delivered")
    assert flash[:alert], "can't skip in_transit"
    post advance_admin_shipment_path(@shipment, to: "in_transit")
    assert_predicate @shipment.reload, :in_transit?
    assert_enqueued_email_with(ShipmentMailer, :delivered, args: [ @shipment ]) do
      post advance_admin_shipment_path(@shipment, to: "delivered")
    end
    assert_predicate @shipment.reload, :delivered?
    assert_predicate @shipment.order.reload, :fulfilled?
    post advance_admin_shipment_path(@shipment, to: "lost")
    assert flash[:alert]
  end

  test "edit the address, retry a failed shipment with a new key, scenario dropdown" do
    patch scenario_admin_shipment_path(@shipment), params: { simulate_scenario: "permanent_failure" }
    assert_equal "permanent_failure", @shipment.reload.simulate_scenario
    patch scenario_admin_shipment_path(@shipment), params: { simulate_scenario: "bogus" }
    assert flash[:alert]

    post request_label_admin_shipment_path(@shipment)
    perform_enqueued_jobs
    assert_predicate @shipment.reload, :failed?

    travel 1.minute do
      patch address_admin_shipment_path(@shipment), params: { order: { ship_line1: "42 Better Rd" } }
      assert_equal "42 Better Rd", @shipment.order.reload.ship_line1
      patch scenario_admin_shipment_path(@shipment), params: { simulate_scenario: "" }
      post retry_admin_shipment_path(@shipment)
      assert_match "-g2", flash[:notice]
      perform_enqueued_jobs
    end
    assert_predicate @shipment.reload, :label_created?

    patch address_admin_shipment_path(@shipment), params: { order: { ship_line1: "too late" } }
    assert flash[:alert]
    post retry_admin_shipment_path(@shipment)
    assert flash[:alert]
  end

  test "the address can't be edited after a timeout failure" do
    @shipment.request!
    @shipment.mark_failed!(message: "timed out", kind: :timeout)
    get admin_shipment_path(@shipment)
    assert_select "form[action='#{address_admin_shipment_path(@shipment)}']", count: 0
    assert_select ".flash-alert", text: /can't be changed until the provider has rejected it/

    patch address_admin_shipment_path(@shipment), params: { order: { ship_line1: "Sneaky Rd" } }
    assert_match(/permanent failure/, flash[:alert])
    assert_not_equal "Sneaky Rd", @shipment.order.reload.ship_line1
  end

  test "after an idempotency conflict the page explains it and offers a retry with a new key" do
    post retry_with_new_key_admin_shipment_path(@shipment) # pending: no conflict
    assert flash[:alert]
    assert_equal 1, @shipment.reload.key_generation

    @shipment.request!
    StubShippingRecord.create!(idempotency_key: @shipment.idempotency_key, request_fingerprint: "different")
    perform_enqueued_jobs { Shipping::RequestLabelJob.perform_later(@shipment.id) }
    get admin_shipment_path(@shipment)
    assert_select ".flash-alert", text: /already has a different request/
    assert_select "form[action='#{retry_with_new_key_admin_shipment_path(@shipment)}'] button[data-turbo-confirm]"

    post retry_with_new_key_admin_shipment_path(@shipment)
    assert_match "-g2", flash[:notice]
    assert_predicate @shipment.reload, :requested?
  end
end
