# Checkout. Scoped to the current user's orders, so another user's order is a 404.
class PaymentsController < ApplicationController
  before_action :set_order
  rate_limit to: 10, within: 1.minute, only: :create, by: -> { Current.user.id }, store: Rails.configuration.x.rate_limit_store,
             with: -> { redirect_to my_activity_path, alert: "Too many payment attempts. Please wait a moment." }

  def new
    return redirect_unpayable unless @order.payable?

    prefill_address
  end

  def create
    return redirect_unpayable unless @order.payable? || @order.payment_pending?

    result = Payments::Charge.call(order: @order, source_token: params[:card_number], form_token: params[:form_token],
                                   address: address_params)
    case result.status
    when :succeeded, :already_paid, :pending
      redirect_to my_activity_path, notice: result.message
    else
      @order.reload.assign_attributes(address_params)
      flash.now[:alert] = result.message
      render :new, status: :unprocessable_entity
    end
  end

  private
    def set_order
      @order = Current.user.orders.includes(:listing).find(params[:order_id])
    end

    def address_params
      params.fetch(:order, {}).permit(*Order::ADDRESS_FIELDS)
    end

    def prefill_address
      return if @order.ship_line1.present?

      @order.assign_attributes(Current.user.last_shipping_address)
      @order.ship_name ||= Current.user.name
      @order.ship_country ||= Rails.configuration.x.shipping.allowed_countries.first
    end

    def redirect_unpayable
      message = @order.payment_pending? ? "We're confirming your payment. You won't be charged twice." : "This order doesn't need payment."
      redirect_to my_activity_path, notice: message
    end
end
