json.data do
  json.partial! "api/v1/admin/users/user", user: @user
  json.bids_count @user.bids.count
  json.orders_count @user.orders.count
end
