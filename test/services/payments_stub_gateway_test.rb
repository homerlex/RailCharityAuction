require "test_helper"

class PaymentsStubGatewayTest < ActiveSupport::TestCase
  setup { @gateway = Payments::StubGateway.new }

  def charge(card, key: SecureRandom.uuid, amount: 1_000)
    @gateway.charge(amount_cents: amount, currency: "usd", source_token: card, idempotency_key: key)
  end

  test "4242 succeeds" do
    result = charge("4242 4242 4242 4242")
    assert result.succeeded?
    assert result.reference.start_with?("ch_stub_")
  end

  test "decline cards" do
    assert_equal "card_declined", charge("4000000000000002").error_code
    assert_equal "insufficient_funds", charge("4000000000009995").error_code
    assert charge("4000000000000002").declined?
  end

  test "timeout before charge records nothing remotely" do
    key = SecureRandom.uuid
    assert_raises(Payments::TimeoutError) { charge("4000000000000119", key: key) }
    assert_nil @gateway.fetch_charge(idempotency_key: key)
  end

  test "timeout after charge records the charge (lost response)" do
    key = SecureRandom.uuid
    assert_raises(Payments::TimeoutError) { charge("4000000000000259", key: key) }
    assert @gateway.fetch_charge(idempotency_key: key).succeeded?
  end

  test "same key and same request returns the stored result without charging again" do
    key = SecureRandom.uuid
    first = charge("4242424242424242", key: key)
    assert_no_difference("StubPaymentCharge.count") do
      assert_equal first.reference, charge("4242424242424242", key: key).reference
    end
  end

  test "same key with a different request raises IdempotencyConflictError" do
    key = SecureRandom.uuid
    charge("4242424242424242", key: key)
    assert_raises(Payments::IdempotencyConflictError) { charge("4000000000000002", key: key) }
    assert_raises(Payments::IdempotencyConflictError) { charge("4242424242424242", key: key, amount: 2_000) }
  end
end
