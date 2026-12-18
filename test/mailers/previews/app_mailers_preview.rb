# Previews at /rails/mailers (development). They use whatever data is in the dev database.
class AuctionMailerPreview < ActionMailer::Preview
  def outbid = AuctionMailer.outbid(User.bidder.first, Listing.active.first)
  def won = AuctionMailer.won(Order.first)
  def not_won = AuctionMailer.not_won(User.bidder.first, Listing.closed.first)
  def listing_cancelled = AuctionMailer.listing_cancelled(User.bidder.first, Listing.cancelled.first)
end

class PaymentMailerPreview < ActionMailer::Preview
  def receipt = PaymentMailer.receipt(Order.where(status: %w[paid fulfilled]).first)
  def failed = PaymentMailer.failed(Order.first)
end

class ShipmentMailerPreview < ActionMailer::Preview
  def label_created = ShipmentMailer.label_created(Shipment.where.not(tracking_number: nil).first)
  def delivered = ShipmentMailer.delivered(Shipment.where.not(tracking_number: nil).first)
end

class AdminMailerPreview < ActionMailer::Preview
  def shipment_failed = AdminMailer.shipment_failed(Shipment.first, "permanent")
  def label_after_cancellation = AdminMailer.label_after_cancellation(Shipment.first)
  def payment_unresolved = AdminMailer.payment_unresolved(Order.first)
end

class PasswordsMailerPreview < ActionMailer::Preview
  def reset = PasswordsMailer.reset(User.take)
end
