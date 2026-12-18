module Admin
  # Every admin page (and Mission Control – Jobs, via base_controller_class) inherits from here.
  class BaseController < ApplicationController
    layout "admin"
    before_action :require_admin

    private
      def require_admin
        return if Current.user&.admin?

        respond_to do |format|
          format.html { redirect_to main_app.root_path, alert: "You are not authorized to view that page." }
          format.any { head :forbidden }
        end
      end
  end
end
