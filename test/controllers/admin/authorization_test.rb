require "test_helper"

class Admin::AuthorizationTest < ActionDispatch::IntegrationTest
  # Route helpers called after a request into a mounted engine pick up its script name, so the
  # expected redirect targets are fixed strings.
  SIGN_IN = "/session/new"
  HOME = "/"

  setup do
    order = create_paid_order
    @paths = [
      admin_root_path, admin_categories_path, new_admin_category_path, edit_admin_category_path(categories(:art)),
      admin_listings_path, new_admin_listing_path, admin_listing_path(listings(:lamp)), edit_admin_listing_path(listings(:lamp)),
      admin_orders_path, admin_order_path(order), admin_shipments_path, admin_shipment_path(order.shipment),
      admin_users_path, admin_user_path(users(:alice)), admin_api_tokens_path, new_admin_api_token_path,
      "/admin/jobs"
    ]
  end

  test "guests are sent to sign in" do
    @paths.each do |path|
      get path
      assert_redirected_to SIGN_IN, "#{path} should require sign-in"
    end
  end

  test "bidders are turned away" do
    sign_in_as(users(:alice))
    @paths.each do |path|
      get path
      assert_response :redirect, "#{path} should be admin-only"
      assert_redirected_to HOME
    end
    post "/admin/listings/#{listings(:draft_vase).id}/publish"
    assert_redirected_to HOME
    assert_predicate listings(:draft_vase).reload, :draft?
  end

  test "admins can open every page, including Mission Control – Jobs" do
    sign_in_as(users(:admin))
    @paths.each do |path|
      get path
      assert_response :success, "#{path} should render for admins"
    end
  end
end
