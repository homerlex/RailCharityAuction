class AdminApiSchema < GraphQL::Schema
  # Each listings resolver may return 100 rows, so charge for that bounded work in query analysis.
  max_complexity 500, count_introspection_fields: false
  max_depth 15, count_introspection_fields: false

  class CategoryType < GraphQL::Schema::Object
    graphql_name "Category"
    field :id, ID, null: false
    field :name, String, null: false
    field :slug, String, null: false
    field :description, String, null: true
    field :position, Integer, null: false
  end

  class ListingType < GraphQL::Schema::Object
    graphql_name "Listing"
    field :id, ID, null: false
    field :title, String, null: false
    field :description, String, null: false
    field :status, String, null: false
    field :starting_price_cents, Integer, null: false
    field :min_increment_cents, Integer, null: false
    field :reserve_price_cents, Integer, null: true
    field :current_price_cents, Integer, null: false
    field :bids_count, Integer, null: false
    field :ends_at, GraphQL::Types::ISO8601DateTime, null: false
    field :published_at, GraphQL::Types::ISO8601DateTime, null: true
    field :closed_at, GraphQL::Types::ISO8601DateTime, null: true
    field :created_at, GraphQL::Types::ISO8601DateTime, null: false
    field :category, CategoryType, null: true
    field :reserve_met, Boolean, null: false
    field :current_price, String, null: false

    def current_price = Money.format(object.current_price_cents)
    def reserve_met = object.reserve_met?
  end

  class StatsType < GraphQL::Schema::Object
    graphql_name "AdminStats"
    field :raised_cents, Integer, null: false
    field :raised, String, null: false
    field :active_listings, Integer, null: false
    field :pending_payments, Integer, null: false
    field :pending_shipments, Integer, null: false
    field :failed_shipments, Integer, null: false
    def raised = Money.format(object.raised_cents)
    def pending_shipments = object.awaiting_shipment
  end

  class QueryType < GraphQL::Schema::Object
    graphql_name "Query"
    field :listings, [ ListingType ], null: false do
      complexity ->(_context, _arguments, child_complexity) { 100 + child_complexity }
      argument :status, String, required: false
      argument :category_id, ID, required: false
    end
    field :listing, ListingType, null: true do
      argument :id, ID, required: true
    end
    field :categories, [ CategoryType ], null: false
    field :stats, StatsType, null: false

    def listings(status: nil, category_id: nil)
      scope = Listing.includes(:category).order(:id)
      scope = scope.where(status:) if status.present?
      scope = scope.where(category_id:) if category_id.present?
      scope.limit(100)
    end

    def listing(id:) = Listing.includes(:category).find_by(id:)
    def categories = Category.order(:position, :id)
    def stats = Reports::Stats.new
  end

  query QueryType
end
