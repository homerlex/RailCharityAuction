require "test_helper"

class PasswordChangesControllerTest < ActionDispatch::IntegrationTest
  test "a forced password change applies to every page" do
    sign_in_as(users(:forced))
    [ root_path, listings_path(tab: "closed"), admin_root_path, admin_listings_path, my_activity_path ].each do |path|
      get path
      assert_redirected_to edit_password_change_path, "expected #{path} to redirect"
    end
    get edit_password_change_path
    assert_response :success
  end

  test "changing the password lifts the redirect and ends other sessions" do
    user = users(:forced)
    other = user.sessions.create!
    sign_in_as(user)
    patch password_change_path, params: { current_password: "password", password: "new-password-1",
                                          password_confirmation: "new-password-1" }
    assert_redirected_to root_path
    assert_not user.reload.must_change_password?
    assert_not Session.exists?(other.id)
    assert Session.exists?(Current.session.id), "the current session stays"
    get admin_root_path
    assert_response :success
  end

  test "wrong current password or mismatch is rejected" do
    sign_in_as(users(:alice))
    patch password_change_path, params: { current_password: "nope", password: "new-password-1", password_confirmation: "new-password-1" }
    assert_response :unprocessable_entity
    patch password_change_path, params: { current_password: "password", password: "new-password-1", password_confirmation: "different" }
    assert_response :unprocessable_entity
  end

  test "requires sign-in" do
    get edit_password_change_path
    assert_redirected_to new_session_path
  end
end
