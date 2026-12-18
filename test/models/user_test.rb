require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "normalizes email and name" do
    user = User.new(email_address: " DOWNCASED@EXAMPLE.COM ", name: "  Jane   Doe ")
    assert_equal "downcased@example.com", user.email_address
    assert_equal "Jane Doe", user.name
  end

  test "defaults to bidder role" do
    assert_predicate User.new, :bidder?
  end

  test "requires name, valid unique email and a password of 8+ characters" do
    user = User.new(name: "", email_address: "nope", password: "short")
    assert_not user.valid?
    assert_includes user.errors[:name], "can't be blank"
    assert_includes user.errors[:email_address], "is invalid"
    assert user.errors[:password].any?

    dup = User.new(name: "X", email_address: users(:alice).email_address, password: "password123")
    assert_not dup.valid?
    assert_includes dup.errors[:email_address], "has already been taken"
  end

  test "role CHECK constraint rejects unknown roles at the database level" do
    assert_check_violation do
      users(:alice).update_column(:role, "superuser")
    end
  end

  test "masked name shows first and last character" do
    assert_equal "J***e", User.new(name: "Jane Doe").masked_name
    assert_equal "A***r", users(:alice).masked_name
  end

  test "masked name for one and two character names shows only the first character" do
    assert_equal "J***", User.new(name: "J").masked_name
    assert_equal "J***", User.new(name: "Jo").masked_name
    assert_equal "***", User.new(name: "").masked_name
  end

  test "change_password! clears the forced flag and ends other sessions" do
    user = users(:forced)
    keep = user.sessions.create!
    other = user.sessions.create!
    user.change_password!(password: "brand-new-pass", password_confirmation: "brand-new-pass", keep_session: keep)
    assert_not user.reload.must_change_password?
    assert Session.exists?(keep.id)
    assert_not Session.exists?(other.id)
    assert user.authenticate("brand-new-pass")
  end

  test "search escapes LIKE wildcards" do
    assert_includes User.search("alice"), users(:alice)
    assert_empty User.search("%")
    assert_empty User.search("_")
  end

  test "last shipping address comes from the latest order with an address" do
    assert_equal({}, users(:alice).last_shipping_address)
    order = create_paid_order(winner: users(:alice))
    assert_equal "1 Main St", users(:alice).reload.last_shipping_address[:ship_line1]
    assert_equal order.ship_city, users(:alice).last_shipping_address[:ship_city]
  end
end
