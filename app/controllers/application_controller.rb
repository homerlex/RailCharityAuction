class ApplicationController < ActionController::Base
  include Authentication
  include Pagy::Backend

  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  before_action :require_password_change
  helper_method :current_user

  private
    def current_user = Current.user

    def rate_limit_store = Rails.configuration.x.rate_limit_store

    # A user with must_change_password is sent to the change-password page from every page.
    def require_password_change
      resume_session
      return unless Current.user&.must_change_password?
      return if controller_name == "password_changes" || (controller_name == "sessions" && action_name == "destroy")

      redirect_to main_app.edit_password_change_path, alert: "Please choose a new password before continuing."
    end
end
