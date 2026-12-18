require "test_helper"

class PaymentAttemptTest < ActiveSupport::TestCase
  test "fingerprint hashes the card token and never stores it" do
    fp = PaymentAttempt.fingerprint("4242 4242 4242 4242")
    assert_equal PaymentAttempt.fingerprint("4242424242424242"), fp
    assert_not_includes fp, "4242"
  end

  test "status CHECK constraint and transitions" do
    order = create_order
    pay_order(order, card: "4000000000000119")
    attempt = order.payment_attempts.last
    assert_predicate attempt, :unknown?
    assert_raises(StateMachine::InvalidTransition) { attempt.transition_to!(:declined) }
    assert_check_violation { attempt.update_column(:status, "maybe") }
  end
end
