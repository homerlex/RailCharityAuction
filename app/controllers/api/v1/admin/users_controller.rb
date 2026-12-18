module Api
  module V1
    module Admin
      class UsersController < BaseController
        def index
          scope = User.search(params[:q]).order(:id)
          scope = scope.where(role: params[:role]) if params[:role].present?
          @users = paginate(scope)
        end

        def show
          @user = User.find(params[:id])
        end
      end
    end
  end
end
