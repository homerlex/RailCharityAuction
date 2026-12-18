# Alerts for every admin.
class AdminMailer < ApplicationMailer
  def shipment_failed(shipment, kind)
    @shipment = shipment
    @kind = kind
    mail to: admin_emails, subject: "[Admin] Shipment ##{shipment.id} failed (#{kind.humanize.downcase})"
  end

  def label_after_cancellation(shipment)
    @shipment = shipment
    mail to: admin_emails, subject: "[Admin] Shipment ##{shipment.id}: label created after cancellation, void it"
  end

  def payment_unresolved(order)
    @order = order
    mail to: admin_emails, subject: "[Admin] Payment for order ##{order.id} still unconfirmed"
  end

  private
    def admin_emails = User.admin.pluck(:email_address)
end
