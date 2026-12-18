module Admin
  class ShipmentsController < BaseController
    before_action :set_shipment, except: :index

    def index
      scope = Shipment.includes(order: %i[listing user]).order(updated_at: :desc, id: :desc)
      scope = scope.where(status: params[:status]) if Shipment.statuses.key?(params[:status])
      @pagy, @shipments = pagy(scope, limit: 50)
    end

    def show
    end

    def request_label
      Shipping::Request.call(@shipment)
      redirect_to admin_shipment_path(@shipment), notice: "Shipment requested. The label job is queued."
    rescue StateMachine::InvalidTransition => e
      redirect_to admin_shipment_path(@shipment), alert: e.message
    end

    def retry
      Shipping::Request.retry(@shipment)
      redirect_to admin_shipment_path(@shipment), notice: "Retry queued (key #{@shipment.idempotency_key})."
    rescue StateMachine::InvalidTransition => e
      redirect_to admin_shipment_path(@shipment), alert: e.message
    end

    def advance
      case params[:to]
      when "in_transit" then @shipment.mark_in_transit!
      when "delivered"
        @shipment.mark_delivered!
        ShipmentMailer.delivered(@shipment).deliver_later
      else raise StateMachine::InvalidTransition, "Unknown status"
      end
      redirect_to admin_shipment_path(@shipment), notice: "Shipment marked #{params[:to].humanize.downcase}."
    rescue StateMachine::InvalidTransition => e
      redirect_to admin_shipment_path(@shipment), alert: e.message
    end

    def address
      @shipment.update_address!(params.expect(order: Order::ADDRESS_FIELDS))
      redirect_to admin_shipment_path(@shipment), notice: "Address updated."
    rescue StateMachine::InvalidTransition, ActiveRecord::RecordInvalid => e
      redirect_to admin_shipment_path(@shipment), alert: e.message
    end

    def scenario
      return head :not_found if Rails.env.production?

      if @shipment.update(simulate_scenario: params[:simulate_scenario])
        redirect_to admin_shipment_path(@shipment), notice: "Simulation scenario set to #{@shipment.effective_scenario}."
      else
        redirect_to admin_shipment_path(@shipment), alert: @shipment.errors.full_messages.to_sentence
      end
    end

    private
      def set_shipment = @shipment = Shipment.includes(:attempts, order: %i[listing user]).find(params[:id])
  end
end
