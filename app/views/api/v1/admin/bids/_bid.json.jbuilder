json.id bid.id
json.listing_id bid.listing_id
json.partial! "api/v1/admin/shared/money", name: "amount", cents: bid.amount_cents
json.bidder do
  json.id bid.user.id
  json.name bid.user.name
  json.email_address bid.user.email_address
end
json.created_at bid.created_at.utc.iso8601
