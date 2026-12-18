json.data @orders, partial: "api/v1/admin/orders/order", as: :order
json.partial! "api/v1/admin/shared/meta", pagy: @pagy
