require "test_helper"

class AdminCreatorTest < ActiveSupport::TestCase
  test "creates a new admin with a random password that must be changed" do
    result = Admin::Creator.call(name: "Jane Doe", email: "Jane@Example.org ")
    assert result.created
    user = result.user
    assert_predicate user, :admin?
    assert_equal "jane@example.org", user.email_address
    assert user.must_change_password?
    assert result.password.length >= 16
    assert user.authenticate(result.password)
  end

  test "promotes an existing user instead of creating a duplicate" do
    assert_no_difference "User.count" do
      result = Admin::Creator.call(name: "Ignored", email: users(:alice).email_address)
      assert_not result.created
      assert_nil result.password
    end
    assert_predicate users(:alice).reload, :admin?
  end

  test "accepts a given password without forcing a change" do
    result = Admin::Creator.call(name: "Ops", email: "ops@example.org", password: "from-stdin-secret")
    assert_nil result.password
    assert_not result.user.must_change_password?
    assert result.user.authenticate("from-stdin-secret")
  end

  test "rejects missing or invalid input" do
    assert_raises(Admin::Creator::InvalidInput) { Admin::Creator.call(name: "X", email: "") }
    assert_raises(Admin::Creator::InvalidInput) { Admin::Creator.call(name: "X", email: "not-an-email") }
    assert_raises(Admin::Creator::InvalidInput) { Admin::Creator.call(name: "", email: "new@example.org") }
    assert_raises(Admin::Creator::InvalidInput) { Admin::Creator.call(name: "X", email: "new@example.org", password: "short") }
  end
end
