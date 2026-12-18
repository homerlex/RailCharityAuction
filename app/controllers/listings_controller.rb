class ListingsController < ApplicationController
  allow_unauthenticated_access

  def index
    @tab = params[:tab] == "closed" ? "closed" : "active"
    @categories = Category.ordered
    @category = @categories.find { |c| c.slug == params[:category] } if params[:category].present?
    @sort = Listing::SORTS.key?(params[:sort]) ? params[:sort] : nil

    scope = @tab == "closed" ? Listing.closed.or(Listing.awaiting_close) : Listing.open_for_bidding
    scope = scope.where(category: @category) if @category
    scope = scope.search(params[:q])
    scope = @sort ? scope.sorted(@sort) : default_order(scope)
    @pagy, @listings = pagy(scope.includes(:category, photos_attachments: :blob))
  end

  def show
    scope = Current.user&.admin? ? Listing.all : Listing.publicly_visible
    @listing = scope.includes(:category, photos_attachments: :blob).find(params[:id])
    @has_bid = Current.user && @listing.bids.exists?(user: Current.user)
  end

  private
    # Active: ending soonest first. Closed: most recently ended first.
    def default_order(scope)
      @tab == "closed" ? scope.order(ends_at: :desc, id: :desc) : scope.sorted("ending")
    end
end
