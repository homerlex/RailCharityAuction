require "test_helper"

class MoneyTest < ActiveSupport::TestCase
  test "formats cents" do
    assert_equal "$0.05", Money.format(5)
    assert_equal "$12.50", Money.format(1_250)
    assert_equal "$1,234,567.89", Money.format(123_456_789)
    assert_equal "-$3.00", Money.format(-300)
    assert_equal "", Money.format(nil)
  end

  test "parses dollar strings without floats" do
    assert_equal 1_999, MoneyAttributes.parse_cents("19.99")
    assert_equal 1_000, MoneyAttributes.parse_cents(10)
    assert_nil MoneyAttributes.parse_cents(" ")
    assert_equal(-1, MoneyAttributes.parse_cents("1.234"))
    assert_equal(-1, MoneyAttributes.parse_cents("-5"))
  end
end
