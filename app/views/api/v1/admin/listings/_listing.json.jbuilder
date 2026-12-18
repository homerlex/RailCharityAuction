json.id listing.id
json.title listing.title
json.description listing.description
json.status listing.status
json.category do
  json.id listing.category.id
  json.name listing.category.name
end
json.partial! "api/v1/admin/shared/money", name: "starting_price", cents: listing.starting_price_cents
json.partial! "api/v1/admin/shared/money", name: "min_increment", cents: listing.min_increment_cents
json.partial! "api/v1/admin/shared/money", name: "reserve_price", cents: listing.reserve_price_cents
json.partial! "api/v1/admin/shared/money", name: "current_price", cents: listing.current_price_cents
json.bids_count listing.bids_count
json.reserve_met listing.reserve_met?
json.high_bid do
  if listing.high_bid
    json.id listing.high_bid.id
    json.partial! "api/v1/admin/shared/money", name: "amount", cents: listing.high_bid.amount_cents
    json.user_id listing.high_bid.user_id
    json.user_name listing.high_bid.user.name
  else
    json.nil!
  end
end
# The winner comes from the order, and only for sold listings.
json.winner do
  if (winner = listing.winner)
    json.id winner.id
    json.name winner.name
    json.email_address winner.email_address
    json.order_id listing.order.id
  else
    json.nil!
  end
end
json.ends_at listing.ends_at.utc.iso8601
json.published_at listing.published_at&.utc&.iso8601
json.closed_at listing.closed_at&.utc&.iso8601
json.created_at listing.created_at.utc.iso8601
