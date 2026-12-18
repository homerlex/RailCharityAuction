require "test_helper"

class PaymentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @order = create_order(winner: users(:alice))
    sign_in_as(users(:alice))
  end

  def pay(card, **address)
    post order_payment_path(@order), params: { form_token: SecureRandom.uuid, card_number: card,
                                               order: FactoryHelper::ADDRESS.merge(address) }
  end

  test "checkout page shows amounts and prefills the name" do
    get new_order_payment_path(@order)
    assert_response :success
    assert_select "input[name='order[ship_name]'][value='Alice Bidder']"
    assert_select "input[name='form_token']"
    assert_select "select[name='order[ship_country]'] option", text: "US"
    assert_includes response.body, Money.format(@order.total_cents)
  end

  test "another user's order is a 404" do
    sign_in_as(users(:bob))
    get new_order_payment_path(@order)
    assert_response :not_found
    post order_payment_path(@order), params: { card_number: "4242424242424242" }
    assert_response :not_found
  end

  test "successful payment redirects to My Activity" do
    pay("4242424242424242")
    assert_redirected_to my_activity_path
    assert_predicate @order.reload, :paid?
  end

  test "declined card re-renders with an error and allows a retry" do
    pay("4000000000000002")
    assert_response :unprocessable_entity
    assert_select ".flash-alert", /declined/
    assert_select "input[name='order[ship_line1]'][value='1 Main St']"
    pay("4242424242424242")
    assert_predicate @order.reload, :paid?
  end

  test "timeout shows the confirming message and the form is no longer offered" do
    pay("4000000000000119")
    assert_redirected_to my_activity_path
    assert_match "won't be charged twice", flash[:notice]
    get new_order_payment_path(@order)
    assert_redirected_to my_activity_path
  end

  test "invalid address re-renders" do
    pay("4242424242424242", ship_country: "CA")
    assert_response :unprocessable_entity
    assert_predicate @order.reload, :awaiting_payment?
  end

  test "next checkout prefills the address from the last order" do
    pay("4242424242424242")
    second = create_order(winner: users(:alice))
    get new_order_payment_path(second)
    assert_select "input[name='order[ship_line1]'][value='1 Main St']"
  end

  test "paid orders can't be paid again" do
    pay("4242424242424242")
    get new_order_payment_path(@order)
    assert_redirected_to my_activity_path
    pay("4242424242424242")
    assert_redirected_to my_activity_path
  end

  test "payment submission is rate limited per user" do
    10.times { pay("4242424242424242", ship_country: "CA") }
    pay("4242424242424242")
    assert_match "Too many", flash[:alert]
    assert_predicate @order.reload, :awaiting_payment?
  end
end
