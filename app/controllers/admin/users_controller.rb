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

    # The only place `role` can change through the web.
    def promote
      @user.update!(role: :admin)
      redirect_to admin_user_path(@user), notice: "#{@user.name} is now an admin."
    end

    def demote
      if @user == Current.user
        redirect_to admin_user_path(@user), alert: "You can't demote yourself."
      elsif User.admin.count <= 1
        redirect_to admin_user_path(@user), alert: "You can't demote the last admin."
      else
        @user.update!(role: :bidder)
        redirect_to admin_user_path(@user), notice: "#{@user.name} is now a bidder."
      end
    end

    private
      def set_user = @user = User.find(params[:id])
  end
end
