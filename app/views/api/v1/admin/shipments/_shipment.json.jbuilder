# Explicit allowlist: no idempotency keys or raw processor responses.
json.id shipment.id
json.order_id shipment.order_id
json.status shipment.status
json.carrier shipment.carrier
json.tracking_number shipment.tracking_number
json.attempts_count shipment.attempts_count
json.reconcile_count shipment.reconcile_count
json.last_error shipment.last_error
json.last_error_kind shipment.last_error_kind
json.partial! "api/v1/admin/shared/address", order: shipment.order
json.requested_at shipment.requested_at&.utc&.iso8601
json.last_attempted_at shipment.last_attempted_at&.utc&.iso8601
json.shipped_at shipment.shipped_at&.utc&.iso8601
json.delivered_at shipment.delivered_at&.utc&.iso8601
json.attempts shipment.attempts do |attempt|
  json.attempt_number attempt.attempt_number
  json.outcome attempt.outcome
  json.duration_ms attempt.duration_ms
  json.error_message attempt.error_message
  json.created_at attempt.created_at.utc.iso8601
  json.updated_at attempt.updated_at.utc.iso8601
end
json.created_at shipment.created_at.utc.iso8601
