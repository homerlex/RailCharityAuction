class ShipmentMailer < ApplicationMailer
  def label_created(shipment)
    @shipment = shipment
    @order = shipment.order
    mail to: @order.user.email_address, subject: "Your item is ready to ship: #{@order.listing.title}"
  end

  def delivered(shipment)
    @shipment = shipment
    @order = shipment.order
    mail to: @order.user.email_address, subject: "Delivered: #{@order.listing.title}"
  end
end
