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

    if @family.update(family_attributes)
      redirect_to settings_notifications_path, notice: t(".success")
    else
      flash.now[:alert] = @family.errors.full_messages.to_sentence
      render :show, status: :unprocessable_entity
    end
  end

  private
    def family_params
      params.require(:family).permit(
        :notify_by_email, :notify_by_ntfy, :ntfy_server_url, :ntfy_topic,
        :quiet_hours_enabled, :quiet_hours_start, :quiet_hours_end,
        enabled_insight_types: []
      )
    end

    # The form posts the types the family wants to KEEP receiving
    # (`enabled_insight_types`, checked = on); the column stores the
    # complement (`muted_insight_types`) so a brand-new family with no row
    # yet defaults every deliverable type to "on" without a data migration.
    def family_attributes
      attrs = family_params.except(:enabled_insight_types)
      enabled = Array(family_params[:enabled_insight_types]).reject(&:blank?)
      attrs[:muted_insight_types] = Insight::Deliverer::DELIVERABLE_TYPES - enabled
      attrs
    end
end
