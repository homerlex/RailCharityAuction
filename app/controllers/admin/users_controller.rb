module Admin
  class UsersController < BaseController
    before_action :set_user, except: :index

    def index
      scope = User.search(params[:q]).order(:name, :id)
      scope = scope.where(role: params[:role]) if User.roles.key?(params[:role])
      @pagy, @users = pagy(scope, limit: 50)
    end

    def show
      @bids = @user.bids.includes(:listing).order(created_at: :desc).limit(100)
      @orders = @user.orders.includes(:listing, :shipment).order(created_at: :desc)
    end

    # The only place `role` can change through the web (rules in Admin::Roles).
    def promote
      Admin::Roles.promote(@user, by: Current.user)
      redirect_to admin_user_path(@user), notice: "#{@user.name} is now an admin."
    rescue Admin::Roles::Error => e
      redirect_to admin_user_path(@user), alert: e.message
    end

    def demote
      Admin::Roles.demote(@user, by: Current.user)
      redirect_to admin_user_path(@user), notice: "#{@user.name} is now a bidder."
    rescue Admin::Roles::Error => e
      redirect_to admin_user_path(@user), alert: e.message
    end

    private
      def set_user = @user = User.find(params[:id])
  end
end
