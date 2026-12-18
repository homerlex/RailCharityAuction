require "test_helper"

class SessionsControllerTest < ActionDispatch::IntegrationTest
  setup { @user = users(:alice) }

  test "new" do
    get new_session_path
    assert_response :success
  end

  test "create with valid credentials" do
    post session_path, params: { email_address: @user.email_address, password: "password" }
    assert_redirected_to root_path
    assert cookies[:session_id]
  end

  test "create sends a user who must change their password to the change page" do
    post session_path, params: { email_address: users(:forced).email_address, password: "password" }
    assert_redirected_to edit_password_change_path
  end

  test "create with invalid credentials" do
    post session_path, params: { email_address: @user.email_address, password: "wrong" }
    assert_redirected_to new_session_path
    assert_nil cookies[:session_id]
  end

  test "destroy" do
    sign_in_as(@user)
    delete session_path
    assert_redirected_to new_session_path
    assert_empty cookies[:session_id]
  end

  test "sign-in is rate limited by IP" do
    10.times { post session_path, params: { email_address: @user.email_address, password: "wrong" } }
    post session_path, params: { email_address: @user.email_address, password: "password" }
    assert_redirected_to new_session_path
    assert_equal "Try again later.", flash[:alert]
    assert_nil cookies[:session_id]
  end
end
