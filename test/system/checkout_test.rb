require "application_system_test_case"

class CheckoutTest < ApplicationSystemTestCase
  setup do
    @listing = create_listing(title: "Checkout Clock")
    place_bid(@listing, users(:alice), 2_000)
    travel_to(@listing.ends_at + 1.second) { Listings::Close.call(@listing) }
    @order = @listing.reload.order
  end

  def pay_with(card)
    sign_in(users(:alice))
    visit my_activity_path
    within("#won") { click_on "Pay now" }
    fill_in_address
    fill_in "Card number", with: card
    click_on "Pay #{Money.format(@order.total_cents)}"
  end

  test "the winner pays with a test card, then sees the label and tracking" do
    pay_with "4242 4242 4242 4242"
    assert_text "Payment received"
    within("#paid") { assert_text "Checkout Clock"; assert_text "Pending" }

    Shipping::Request.call(@order.reload.shipment)
    perform_enqueued_jobs(only: Shipping::RequestLabelJob)
    visit my_activity_path
    within("#paid") do
      assert_text "Label created"
      assert_text @order.shipment.reload.tracking_number
    end
  end

  test "declined card shows an error and a retry with a good card succeeds" do
    pay_with "4000 0000 0000 0002"
    assert_text "Your card was declined"
    assert_field "Address line 1", with: "1 Main St"
    fill_in "Card number", with: "4242424242424242"
    click_on "Pay #{Money.format(@order.total_cents)}"
    assert_text "Payment received"
  end

  test "timeout after charge shows confirming, then paid after the reconcile job" do
    pay_with "4000 0000 0000 0259"
    assert_text "We're confirming your payment"
    visit my_activity_path
    assert_text "Confirming your payment…"
    perform_enqueued_jobs(only: Payments::ReconcileJob)
    visit my_activity_path
    within("#paid") { assert_text "Checkout Clock" }
  end
end
