require "test_helper"

class PasswordsControllerTest < ActionDispatch::IntegrationTest
  setup { @user = users(:alice) }

  test "new" do
    get new_password_path
    assert_response :success
  end

  test "create" do
    post passwords_path, params: { email_address: @user.email_address }
    assert_enqueued_email_with PasswordsMailer, :reset, args: [ @user ]
    assert_redirected_to new_session_path
    follow_redirect!
    assert_notice "reset instructions sent"
  end

  test "create for an unknown user redirects but sends no mail" do
    post passwords_path, params: { email_address: "missing-user@example.com" }
    assert_enqueued_emails 0
    assert_redirected_to new_session_path
  end

  test "create is rate limited" do
    10.times { post passwords_path, params: { email_address: "x@example.com" } }
    post passwords_path, params: { email_address: @user.email_address }
    assert_redirected_to new_password_path
    assert_enqueued_emails 0
  end

  test "edit" do
    get edit_password_path(@user.password_reset_token)
    assert_response :success
  end

  test "edit with invalid password reset token" do
    get edit_password_path("invalid token")
    assert_redirected_to new_password_path
    follow_redirect!
    assert_notice "reset link is invalid"
  end

  test "update resets the password, clears a forced change and ends sessions" do
    user = users(:forced)
    user.sessions.create!
    assert_changes -> { user.reload.password_digest } do
      put password_path(user.password_reset_token), params: { password: "new-password", password_confirmation: "new-password" }
      assert_redirected_to new_session_path
    end
    assert_not user.must_change_password?
    assert_empty user.sessions
  end

  test "update with non matching passwords" do
    token = @user.password_reset_token
    assert_no_changes -> { @user.reload.password_digest } do
      put password_path(token), params: { password: "no-match-1", password_confirmation: "match-2-no" }
      assert_redirected_to edit_password_path(token)
    end
    follow_redirect!
    assert_notice "doesn't match"
  end

  private
    def assert_notice(text)
      assert_select "div", /#{text}/
    end
end
