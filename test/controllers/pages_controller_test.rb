require "test_helper"

class PagesControllerTest < ActionDispatch::IntegrationTest
  test "home page says hello" do
    get root_path
    assert_response :success
    assert_select "h1", "Hello Rails Charity"
  end
end
