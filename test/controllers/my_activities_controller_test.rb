require "test_helper"

class MyActivitiesControllerTest < ActionDispatch::IntegrationTest
  test "requires sign-in" do
    get my_activity_path
    assert_redirected_to new_session_path
  end

  test "shows every section from orders and bids" do
    alice = users(:alice)
    place_bid(listings(:lamp), alice, 1_000)                     # bidding, winning
    place_bid(listings(:atlas), alice, 5_000)
    place_bid(listings(:atlas), users(:bob), 6_000)              # bidding, outbid
    won = create_order(winner: alice, title: "Won Painting")      # awaiting payment
    paid = create_paid_order(winner: alice, title: "Paid Vase")   # paid / shipping
    unsold = create_listing(title: "Reserve Rug", reserve_price_cents: 9_000)
    place_bid(unsold, alice, 1_000)
    travel_to(unsold.ends_at + 1.second) { Listings::Close.call(unsold) } # alice had the high bid but no win
    lost = create_listing(title: "Lost Lantern")
    place_bid(lost, alice, 1_000)
    place_bid(lost, users(:bob), 1_100)
    travel_to(lost.ends_at + 1.second) { Listings::Close.call(lost) }

    sign_in_as(alice)
    get my_activity_path
    assert_response :success
    assert_select "#bidding_listing_#{listings(:lamp).id} .badge-winning", text: "Winning"
    assert_select "#bidding_listing_#{listings(:atlas).id} .badge-outbid", text: "Outbid"
    assert_select "#won #order_#{won.id} a", text: "Pay now"
    assert_select "#paid #order_#{paid.id}", text: /Paid Vase/
    assert_select "#not-won #not_won_listing_#{unsold.id} .badge-reserve-not-met", text: "Reserve not met"
    assert_select "#not-won #not_won_listing_#{lost.id} .badge-outbid"
    assert_select "#not-won", text: /Won Painting/, count: 0
  end

  test "payment pending shows confirming, without a pay button" do
    order = create_order(winner: users(:alice))
    pay_order(order, card: "4000000000000119")
    sign_in_as(users(:alice))
    get my_activity_path
    assert_select "#order_#{order.id}", text: /Confirming your payment/
    assert_select "#order_#{order.id} a", text: "Pay now", count: 0
  end
end
