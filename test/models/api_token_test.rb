require "test_helper"

class ApiTokenTest < ActiveSupport::TestCase
  test "issue! stores only a digest and exposes the plain token once" do
    token = ApiToken.issue!(user: users(:admin), name: "CI")
    assert token.plain_token.start_with?("rca_")
    assert_equal ApiToken.digest(token.plain_token), token.token_digest
    assert_nil ApiToken.find(token.id).plain_token
  end

  test "authenticate finds usable tokens only" do
    token = ApiToken.issue!(user: users(:admin), name: "CI")
    assert_equal token, ApiToken.authenticate(token.plain_token)
    assert_nil ApiToken.authenticate("rca_wrong")
    assert_nil ApiToken.authenticate(nil)

    token.revoke!
    assert_nil ApiToken.authenticate(token.plain_token)
    assert_equal "revoked", token.status

    expired = ApiToken.issue!(user: users(:admin), name: "old", expires_at: 1.minute.from_now)
    travel 2.minutes do
      assert_nil ApiToken.authenticate(expired.plain_token)
      assert_equal "expired", expired.status
    end
    assert_equal "active", expired.status
  end
end
