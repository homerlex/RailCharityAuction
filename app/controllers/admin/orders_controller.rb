module Admin
  class OrdersController < BaseController
    before_action :set_order, except: :index

    def index
      scope = Order.includes(:listing, :user, :shipment).order(updated_at: :desc, id: :desc)
      scope = scope.where(status: params[:status]) if Order.statuses.key?(params[:status])
      @pagy, @orders = pagy(scope, limit: 50)
    end

    def show
    end

    def cancel
      Orders::Cancel.call(@order)
      redirect_to admin_order_path(@order), notice: "Order cancelled."
    rescue Orders::Cancel::Error => e
      redirect_to admin_order_path(@order), alert: e.message
    end

    def refund
      Orders::Refund.call(@order, by: Current.user, note: params[:refund_note])
      redirect_to admin_order_path(@order), notice: "Order marked refunded."
    rescue Orders::Refund::Error => e
      redirect_to admin_order_path(@order), alert: e.message
    end

    def settle_paid
      Payments::ManualSettle.mark_paid(@order, reference: params[:payment_reference])
      redirect_to admin_order_path(@order), notice: "Payment marked as received."
    rescue Payments::ManualSettle::Error => e
      redirect_to admin_order_path(@order), alert: e.message
    end

    def settle_not_charged
      Payments::ManualSettle.mark_not_charged(@order)
      redirect_to admin_order_path(@order), notice: "Payment marked as not charged. The winner can pay again."
    rescue Payments::ManualSettle::Error => e
      redirect_to admin_order_path(@order), alert: e.message
    end

    private
      def set_order = @order = Order.includes(:listing, :user, :payment_attempts).find(params[:id])
  end
end
