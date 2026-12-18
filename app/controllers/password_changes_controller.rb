# Change password (voluntary, or forced by must_change_password). Ends all other sessions.
class PasswordChangesController < ApplicationController
  def edit
  end

  def update
    unless Current.user.authenticate(params[:current_password].to_s)
      flash.now[:alert] = "Your current password is incorrect."
      return render :edit, status: :unprocessable_entity
    end

    Current.user.change_password!(password: params[:password].to_s, password_confirmation: params[:password_confirmation].to_s,
                                  keep_session: Current.session)
    redirect_to root_path, notice: "Your password has been changed. Your other sessions were signed out."
  rescue ActiveRecord::RecordInvalid => e
    flash.now[:alert] = e.record.errors.full_messages.to_sentence
    render :edit, status: :unprocessable_entity
  end
end
