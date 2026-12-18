require "application_system_test_case"

class AdminFlowTest < ApplicationSystemTestCase
  test "an admin creates a listing with a photo and publishes it" do
    sign_in(users(:admin))
    click_on "Back office"
    click_on "Listings"
    click_on "New listing"
    fill_in "Title", with: "Signed Football"
    select "Art & Collectibles", from: "Category"
    fill_in "Description (plain text)", with: "Signed by the whole team."
    fill_in "Starting price ($)", with: "50"
    fill_in "Minimum increment ($)", with: "5"
    attach_file "listing[photos][]", file_fixture("photo.png")
    click_on "Save draft"
    assert_text "Listing saved as a draft"
    click_on "Publish"
    assert_text "Listing published"

    visit root_path
    assert_text "Signed Football"
    click_on "Signed Football"
    assert_selector "img.gallery-main"
  end

  test "a permanently failed shipment is fixed by editing the address and retrying" do
    shipment = create_paid_order(title: "Fragile Vase").shipment
    shipment.update!(simulate_scenario: "permanent_failure")
    Shipping::Request.call(shipment)
    perform_enqueued_jobs(only: Shipping::RequestLabelJob)
    assert_predicate shipment.reload, :failed?

    sign_in(users(:admin))
    visit admin_shipments_path(status: "failed")
    click_on "##{shipment.id}"
    assert_text "invalid_address"
    select "success", from: "simulate_scenario"
    click_on "Set scenario"
    assert_text "Simulation scenario set to success"
    fill_in "Line 1", with: "500 Corrected Ave"
    click_on "Save address"
    assert_text "Address updated"
    assert_text "new key (generation 2)"
    click_on "Retry"
    assert_text "shipment-#{shipment.id}-g2"
    perform_enqueued_jobs(only: Shipping::RequestLabelJob)
    visit admin_shipment_path(shipment)
    assert_selector "h1 .badge-label-created"
    within("#shipment-attempts") do
      assert_text "shipment-#{shipment.id}-g1"
      assert_text "shipment-#{shipment.id}-g2"
    end
  end

  test "after an idempotency conflict an admin retries with a new key" do
    shipment = create_paid_order(title: "Conflicted Clock").shipment
    StubShippingRecord.create!(idempotency_key: shipment.idempotency_key, request_fingerprint: "an earlier request")
    Shipping::Request.call(shipment)
    perform_enqueued_jobs(only: Shipping::RequestLabelJob)
    assert_predicate shipment.reload, :idempotency_conflict?

    sign_in(users(:admin))
    visit admin_shipment_path(shipment)
    assert_text "already has a different request"
    accept_confirm { click_on "Retry with a new key" }
    assert_text "Retry queued with a new key (shipment-#{shipment.id}-g2)"
    perform_enqueued_jobs(only: Shipping::RequestLabelJob)
    visit admin_shipment_path(shipment)
    assert_selector "h1 .badge-label-created"
  end
end
