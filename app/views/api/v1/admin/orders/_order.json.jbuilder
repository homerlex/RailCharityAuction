# Explicit allowlist: no idempotency keys, form tokens, fingerprints or raw gateway responses.
json.id order.id
json.listing_id order.listing_id
json.status order.status
json.user do
  json.id order.user.id
  json.name order.user.name
  json.email_address order.user.email_address
end
json.partial! "api/v1/admin/shared/money", name: "amount", cents: order.amount_cents
json.partial! "api/v1/admin/shared/money", name: "shipping", cents: order.shipping_cents
json.partial! "api/v1/admin/shared/money", name: "total", cents: order.total_cents
json.partial! "api/v1/admin/shared/address", order: order
json.payment_reference order.payment_reference
json.paid_at order.paid_at&.utc&.iso8601
json.payment_due_at order.payment_due_at&.utc&.iso8601
json.refunded_at order.refunded_at&.utc&.iso8601
json.refund_note order.refund_note
json.payment_attempts order.payment_attempts do |attempt|
  json.id attempt.id
  json.status attempt.status
  json.partial! "api/v1/admin/shared/money", name: "amount", cents: attempt.amount_cents
  json.error_code attempt.error_code
  json.created_at attempt.created_at.utc.iso8601
  json.updated_at attempt.updated_at.utc.iso8601
end
json.created_at order.created_at.utc.iso8601
