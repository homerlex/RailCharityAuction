module My
  # Everything here comes from orders and bids, never from high_bid alone on a closed listing.
  class ActivitiesController < ApplicationController
    def show
      user = Current.user
      bid_listing_ids = user.bids.select(:listing_id)

      bidding = Listing.active.where(id: bid_listing_ids).includes(:high_bid, photos_attachments: :blob).order(:ends_at, :id)
      @pagy_bidding, @bidding = pagy(bidding, page_param: :bidding_page, limit: 10)
      @my_max_bids = user.bids.where(listing_id: @bidding.map(&:id)).group(:listing_id).maximum(:amount_cents)

      orders = user.orders.includes(:listing, :shipment).order(updated_at: :desc)
      @awaiting = orders.where(status: %w[awaiting_payment payment_failed payment_pending])
      @paid = orders.where(status: %w[paid fulfilled refunded])

      not_won = Listing.closed.where(id: bid_listing_ids).where.not(id: user.orders.select(:listing_id)).order(closed_at: :desc, id: :desc)
      @pagy_not_won, @not_won = pagy(not_won, page_param: :not_won_page, limit: 10)
      @my_max_bids.merge!(user.bids.where(listing_id: @not_won.map(&:id)).group(:listing_id).maximum(:amount_cents))
    end
  end
end
