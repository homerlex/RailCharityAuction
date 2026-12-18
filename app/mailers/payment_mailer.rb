class PaymentMailer < ApplicationMailer
  def receipt(order)
    @order = order
    mail to: order.user.email_address, subject: "Payment receipt: #{order.listing.title}"
  end

  # Declined after reconcile, or the gateway never charged: ask the winner to try again.
  def failed(order)
    @order = order
    mail to: order.user.email_address, subject: "Your payment didn't go through: #{order.listing.title}"
  end
end
