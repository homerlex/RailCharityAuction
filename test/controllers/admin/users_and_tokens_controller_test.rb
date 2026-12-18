require "test_helper"

class Admin::UsersAndTokensControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as(users(:admin)) }

  test "user list search and role filter" do
    get admin_users_path(q: "alice")
    assert_select "#user_#{users(:alice).id}"
    assert_select "#user_#{users(:bob).id}", count: 0
    get admin_users_path(role: "admin")
    assert_select "#user_#{users(:alice).id}", count: 0
    create_paid_order(winner: users(:alice))
    get admin_user_path(users(:alice))
    assert_response :success
  end

  test "promote and demote, but never yourself" do
    post promote_admin_user_path(users(:alice))
    assert_predicate users(:alice).reload, :admin?
    post demote_admin_user_path(users(:admin))
    assert_match "yourself", flash[:alert]
    assert_predicate users(:admin).reload, :admin?
    post demote_admin_user_path(users(:alice))
    assert_predicate users(:alice).reload, :bidder?
  end

  test "create shows the token once, revoke disables it" do
    post admin_api_tokens_path, params: { api_token: { name: "Reporting", expires_in_days: "30" } }
    assert_response :success
    plain = css_select("#plain-token").text.strip
    token = ApiToken.authenticate(plain)
    assert token
    assert_in_delta 30.days.from_now.to_f, token.expires_at.to_f, 60

    get admin_api_tokens_path
    assert_not_includes response.body, plain
    delete admin_api_token_path(token)
    assert_nil ApiToken.authenticate(plain)
  end

  test "token validation errors" do
    post admin_api_tokens_path, params: { api_token: { name: "" } }
    assert_response :unprocessable_entity
    post admin_api_tokens_path, params: { api_token: { name: "x", expires_in_days: "soon" } }
    assert_response :unprocessable_entity
  end

  test "dashboard counts" do
    create_order
    shipment = create_requested_shipment
    shipment.mark_failed!(message: "x", kind: :permanent)
    get admin_root_path
    assert_select ".stat-alert", minimum: 1
    assert_includes response.body, "Total raised"
  end
end
