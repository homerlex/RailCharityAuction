json.data @listings, partial: "api/v1/admin/listings/listing", as: :listing
json.partial! "api/v1/admin/shared/meta", pagy: @pagy
