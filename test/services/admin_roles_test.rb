require "test_helper"

class AdminRolesTest < ActiveSupport::TestCase
  test "promote makes a user an admin" do
    Admin::Roles.promote(users(:alice), by: users(:admin))
    assert_predicate users(:alice).reload, :admin?
  end

  test "demote: not yourself, not a non-admin, not the last admin" do
    error = assert_raises(Admin::Roles::Error) { Admin::Roles.demote(users(:admin), by: users(:admin)) }
    assert_match "yourself", error.message
    error = assert_raises(Admin::Roles::Error) { Admin::Roles.demote(users(:alice), by: users(:admin)) }
    assert_match "isn't an admin", error.message

    User.admin.where.not(id: users(:admin).id).update_all(role: "bidder")
    other = create_user(role: :admin)
    Admin::Roles.demote(other, by: users(:admin))
    assert_predicate other.reload, :bidder?
    assert_equal 1, User.admin.count
  end

  test "the acting user must still be an admin when the change runs" do
    actor = create_user(role: :admin)
    target = create_user(role: :admin)
    User.where(id: actor.id).update_all(role: "bidder") # demoted after their page loaded
    error = assert_raises(Admin::Roles::Error) { Admin::Roles.demote(target, by: actor) }
    assert_match "no longer an admin", error.message
    assert_raises(Admin::Roles::Error) { Admin::Roles.promote(users(:alice), by: actor) }
    assert_predicate target.reload, :admin?
    assert_predicate users(:alice).reload, :bidder?
  end
end
