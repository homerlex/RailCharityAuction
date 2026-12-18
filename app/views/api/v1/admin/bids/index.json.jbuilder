json.data @bids, partial: "api/v1/admin/bids/bid", as: :bid
json.partial! "api/v1/admin/shared/meta", pagy: @pagy
