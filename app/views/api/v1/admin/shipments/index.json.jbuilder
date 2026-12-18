json.data @shipments, partial: "api/v1/admin/shipments/shipment", as: :shipment
json.partial! "api/v1/admin/shared/meta", pagy: @pagy
