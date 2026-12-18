json.data @users, partial: "api/v1/admin/users/user", as: :user
json.partial! "api/v1/admin/shared/meta", pagy: @pagy
