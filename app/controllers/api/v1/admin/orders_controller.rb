module Api
  module V1
    module Admin
      class OrdersController < BaseController
        def index
          scope = Order.includes(:user, :payment_attempts).order(:id)
          scope = scope.where(status: params[:status]) if params[:status].present?
          @orders = paginate(scope)
        end

        def show
          @order = Order.includes(:user, :payment_attempts).find(params[:id])
        end
      end
    end
  end
end
