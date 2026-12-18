require "test_helper"

class MailersTest < ActionMailer::TestCase
  setup do
    @order = create_paid_order(winner: users(:alice), title: "Mailer Lamp")
    @listing = @order.listing
  end

  test "outbid" do
    mail = AuctionMailer.outbid(users(:bob), listings(:lamp))
    assert_equal [ "bob@example.com" ], mail.to
    assert_match "outbid", mail.subject
    assert_match "http://example.com/listings/#{listings(:lamp).id}", mail.body.encoded
  end

  test "won has the pay link" do
    mail = AuctionMailer.won(@order)
    assert_equal [ "alice@example.com" ], mail.to
    assert_match "/orders/#{@order.id}/payment", mail.body.encoded
    assert_match Money.format(@order.total_cents), mail.body.encoded
  end

  test "not won mentions the reserve when it wasn't met" do
    listing = create_listing(reserve_price_cents: 9_000)
    place_bid(listing, users(:bob), 1_000)
    travel_to(listing.ends_at + 1.second) { Listings::Close.call(listing) }
    mail = AuctionMailer.not_won(users(:bob), listing.reload)
    assert_equal [ "bob@example.com" ], mail.to
    assert_match "reserve price was not met", mail.body.encoded
    assert_match "didn't win", AuctionMailer.not_won(users(:bob), @listing).body.encoded
  end

  test "listing cancelled" do
    mail = AuctionMailer.listing_cancelled(users(:bob), listings(:lamp))
    assert_match "cancelled", mail.subject
    assert_match "http://example.com/listings", mail.body.encoded
  end

  test "payment receipt and failure" do
    receipt = PaymentMailer.receipt(@order)
    assert_equal [ "alice@example.com" ], receipt.to
    assert_match @order.payment_reference, receipt.body.encoded
    assert_match "http://example.com/my/activity", receipt.body.encoded
    failed = PaymentMailer.failed(@order)
    assert_match "/orders/#{@order.id}/payment", failed.body.encoded
  end

  test "shipment label created and delivered" do
    shipment = @order.shipment
    shipment.request!
    shipment.label_created!(tracking_number: "TRACK123", carrier: "UPS")
    mail = ShipmentMailer.label_created(shipment)
    assert_equal [ "alice@example.com" ], mail.to
    assert_match "TRACK123", mail.body.encoded
    assert_match "Delivered", ShipmentMailer.delivered(shipment).subject
  end

  test "admin alerts go to every admin" do
    mail = AdminMailer.shipment_failed(@order.shipment, "retries_exhausted")
    assert_equal User.admin.pluck(:email_address).sort, mail.to.sort
    assert_match "/admin/shipments/#{@order.shipment.id}", mail.body.encoded
    mail = AdminMailer.label_after_cancellation(@order.shipment)
    assert_match "Void this label", mail.body.encoded
    mail = AdminMailer.payment_unresolved(@order)
    assert_match "/admin/orders/#{@order.id}", mail.body.encoded
  end

  test "password reset" do
    mail = PasswordsMailer.reset(users(:alice))
    assert_equal [ "alice@example.com" ], mail.to
    assert_match "/passwords/", mail.body.encoded
  end
end
