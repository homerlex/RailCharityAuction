module Admin
  class ApiTokensController < BaseController
    def index
      @api_tokens = ApiToken.includes(:user).order(created_at: :desc)
    end

    def new
      @api_token = ApiToken.new
    end

    def create
      expires_at = params.dig(:api_token, :expires_in_days).presence&.then { Integer(it).days.from_now }
      @api_token = ApiToken.issue!(user: Current.user, name: params.dig(:api_token, :name), expires_at: expires_at)
      # The plain token is shown once, on this page only.
      @plain_token = @api_token.plain_token
      render :created
    rescue ActiveRecord::RecordInvalid => e
      @api_token = e.record
      render :new, status: :unprocessable_entity
    rescue ArgumentError
      @api_token = ApiToken.new(name: params.dig(:api_token, :name))
      flash.now[:alert] = "Expiry must be a whole number of days."
      render :new, status: :unprocessable_entity
    end

    def destroy
      ApiToken.find(params[:id]).revoke!
      redirect_to admin_api_tokens_path, notice: "Token revoked."
    end
  end
end
