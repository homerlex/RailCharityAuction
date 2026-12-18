require "test_helper"

class BidsControllerTest < ActionDispatch::IntegrationTest
  setup { @listing = listings(:lamp) }

  test "guests are redirected to sign in" do
    post listing_bids_path(@listing), params: { amount: "20.00" }
    assert_redirected_to new_session_path
    assert_equal 0, @listing.bids.count
  end

  test "places a bid" do
    sign_in_as(users(:alice))
    post listing_bids_path(@listing), params: { amount: "12.50" }
    assert_redirected_to listing_path(@listing)
    assert_equal 1_250, @listing.reload.current_price_cents
    follow_redirect!
    assert_select ".flash-notice", /\$12\.50/
  end

  test "rejects a bid that is too low or malformed with a clear message" do
    sign_in_as(users(:alice))
    post listing_bids_path(@listing), params: { amount: "5" }
    assert_redirected_to listing_path(@listing)
    assert_match "at least $10.00", flash[:alert]
    post listing_bids_path(@listing), params: { amount: "lots" }
    assert_match "at least", flash[:alert]
    assert_equal 0, @listing.bids.count
  end

  test "rejects bids on an ended listing" do
    sign_in_as(users(:alice))
    post listing_bids_path(listings(:expired_print)), params: { amount: "100" }
    assert_equal "This auction has ended.", flash[:alert]
  end

  test "drafts are not found" do
    sign_in_as(users(:alice))
    post listing_bids_path(listings(:draft_vase)), params: { amount: "100" }
    assert_response :not_found
  end

  test "rate limited per user, not per IP" do
    sign_in_as(users(:alice))
    10.times { post listing_bids_path(@listing), params: { amount: "1" } }
    post listing_bids_path(@listing), params: { amount: "50" }
    assert_match "too fast", flash[:alert]
    assert_equal 0, @listing.bids.count

    sign_in_as(users(:bob)) # same IP, different user
    post listing_bids_path(@listing), params: { amount: "50" }
    assert_equal 1, @listing.bids.count
  end
end
