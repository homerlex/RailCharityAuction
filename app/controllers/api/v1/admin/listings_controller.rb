module Api
  module V1
    module Admin
      class ListingsController < BaseController
        def index
          scope = Listing.includes(:category, high_bid: :user, order: :user).order(:id)
          scope = scope.where(status: params[:status]) if params[:status].present?
          scope = scope.where(category_id: params[:category_id]) if params[:category_id].present?
          scope = scope.where(ends_at: ...time_param(:ends_before)) if params[:ends_before].present?
          scope = scope.where(ends_at: time_param(:ends_after)..) if params[:ends_after].present?
          @listings = paginate(scope)
        end

        def show
          @listing = Listing.includes(:category, high_bid: :user, order: :user).find(params[:id])
        end

        def bids
          listing = Listing.find(params[:id])
          @bids = paginate(listing.bids.includes(:user).highest_first)
          render "api/v1/admin/bids/index"
        end
      end
    end
  end
end
