require "test_helper"

class CategoryTest < ActiveSupport::TestCase
  test "slug is generated from the name and used as the param" do
    category = Category.create!(name: "Fine Wine & Food")
    assert_equal "fine-wine-food", category.slug
    assert_equal "fine-wine-food", category.to_param
  end

  test "names and slugs are unique" do
    assert_not Category.new(name: categories(:art).name).valid?
    assert_not Category.new(name: "Other", slug: categories(:art).slug).valid?
  end

  test "can't be destroyed while it has listings" do
    assert_not categories(:art).destroy
    assert categories(:empty).destroy
  end
end
