module Api
  module V1
    module Admin
      class ShipmentsController < BaseController
        def index
          scope = Shipment.includes(:attempts, :order).order(:id)
          scope = scope.where(status: params[:status]) if params[:status].present?
          @shipments = paginate(scope)
        end

        def show
          @shipment = Shipment.includes(:attempts, :order).find(params[:id])
        end
      end
    end
  end
end
