json.shipping_address do
  json.name order.ship_name
  json.line1 order.ship_line1
  json.line2 order.ship_line2
  json.city order.ship_city
  json.region order.ship_region
  json.postal_code order.ship_postal_code
  json.country order.ship_country
end
