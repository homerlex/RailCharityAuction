module Api
  module V1
    module Admin
      class BidsController < BaseController
        def index
          scope = Bid.includes(:user).order(created_at: :desc, id: :desc)
          scope = scope.where(user_id: params[:user_id]) if params[:user_id].present?
          scope = scope.where(listing_id: params[:listing_id]) if params[:listing_id].present?
          @bids = paginate(scope)
        end
      end
    end
  end
end
