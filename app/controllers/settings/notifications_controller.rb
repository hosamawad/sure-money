# Family-level out-of-app alert settings (email + ntfy push), delivered by
# Insight::Deliverer. Admin-only because the channels notify the whole family.
class Settings::NotificationsController < ApplicationController
  layout "settings"

  before_action :require_admin!

  def show
    @family = Current.family
  end

  def update
    @family = Current.family

    if @family.update(family_params)
      redirect_to settings_notifications_path, notice: t(".success")
    else
      flash.now[:alert] = @family.errors.full_messages.to_sentence
      render :show, status: :unprocessable_entity
    end
  end

  private
    def family_params
      params.require(:family).permit(:notify_by_email, :notify_by_ntfy, :ntfy_server_url, :ntfy_topic)
    end
end
