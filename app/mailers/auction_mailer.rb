class AuctionMailer < ApplicationMailer
  def outbid(user, listing)
    @user = user
    @listing = listing
    mail to: user.email_address, subject: "You've been outbid on #{listing.title}"
  end

  def won(order)
    @order = order
    @listing = order.listing
    mail to: order.user.email_address, subject: "You won #{@listing.title}!"
  end

  # Also covers "reserve not met" (the listing closed unsold).
  def not_won(user, listing)
    @user = user
    @listing = listing
    mail to: user.email_address, subject: "Auction ended: #{listing.title}"
  end

  def listing_cancelled(user, listing)
    @user = user
    @listing = listing
    mail to: user.email_address, subject: "Auction cancelled: #{listing.title}"
  end
end
