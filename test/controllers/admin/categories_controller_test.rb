require "test_helper"

class Admin::CategoriesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as(users(:admin)) }

  test "create, update, validation errors" do
    post admin_categories_path, params: { category: { name: "Garden Tools", position: 5 } }
    assert_redirected_to admin_categories_path
    category = Category.find_by!(slug: "garden-tools")
    patch admin_category_path(category), params: { category: { name: "Garden & Tools" } }
    assert_equal "Garden & Tools", category.reload.name
    post admin_categories_path, params: { category: { name: "" } }
    assert_response :unprocessable_entity
    patch admin_category_path(category), params: { category: { name: categories(:art).name } }
    assert_response :unprocessable_entity
  end

  test "deletion is blocked while listings exist" do
    delete admin_category_path(categories(:art))
    assert_match "has listings", flash[:alert]
    assert Category.exists?(categories(:art).id)
    delete admin_category_path(categories(:empty))
    assert_not Category.exists?(categories(:empty).id)
  end
end
