class BidsController < ApplicationController
  rate_limit to: 10, within: 1.minute, by: -> { Current.user.id }, store: Rails.configuration.x.rate_limit_store,
             with: -> { redirect_to listing_path(params[:listing_id]), alert: "You're bidding too fast. Please wait a moment." }

  def create
    @listing = Listing.publicly_visible.find(params[:listing_id])
    amount = MoneyAttributes.parse_cents(params[:amount])
    Bids::Place.call(listing: @listing, user: Current.user, amount_cents: amount)
    redirect_to @listing, notice: "Your bid of #{Money.format(amount)} was placed. You're the high bidder!"
  rescue Bids::Place::Error => e
    redirect_to @listing, alert: e.message
  end
end
