json.data do
  json.partial! "api/v1/admin/shared/money", name: "raised", cents: @stats[:raised_cents]
  json.active_listings @stats[:active_listings]
  json.pending_payments @stats[:pending_payments]
  json.pending_shipments @stats[:pending_shipments]
  json.failed_shipments @stats[:failed_shipments]
end
