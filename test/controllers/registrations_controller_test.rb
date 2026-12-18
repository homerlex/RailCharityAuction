require "test_helper"

class RegistrationsControllerTest < ActionDispatch::IntegrationTest
  def sign_up(**overrides)
    post sign_up_path, params: { user: { name: "New Bidder", email_address: "new@example.com", password: "password123",
                                         password_confirmation: "password123" }.merge(overrides) }
  end

  test "sign-up page is public" do
    get sign_up_path
    assert_response :success
    assert_select "form input[name='user[email_address]']"
  end

  test "creates a bidder and signs them in" do
    assert_difference("User.count") { sign_up }
    assert_redirected_to root_path
    user = User.find_by!(email_address: "new@example.com")
    assert_predicate user, :bidder?
    assert cookies[:session_id]
  end

  test "role can't be injected" do
    sign_up(role: "admin")
    assert_predicate User.find_by!(email_address: "new@example.com"), :bidder?
  end

  test "shows errors" do
    assert_no_difference("User.count") { sign_up(email_address: users(:alice).email_address, password_confirmation: "nope") }
    assert_response :unprocessable_entity
    assert_select ".flash-alert li", minimum: 1
  end

  test "signed-in users are sent home" do
    sign_in_as(users(:alice))
    get sign_up_path
    assert_redirected_to root_path
  end

  test "sign-up is rate limited" do
    10.times { |i| sign_up(email_address: "rl#{i}@example.com") }
    sign_up(email_address: "eleventh@example.com")
    assert_redirected_to sign_up_path
    assert_nil User.find_by(email_address: "eleventh@example.com")
  end
end
