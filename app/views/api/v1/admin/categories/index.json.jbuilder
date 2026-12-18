json.data @categories, partial: "api/v1/admin/categories/category", as: :category
json.partial! "api/v1/admin/shared/meta", pagy: @pagy
