# Delivers a single Insight to a user's inbox. The insight's own title and
# body are the whole story — the mailer just wraps them with a link back to
# the app. Sent by Insight::Deliverer when a family has email alerts enabled.
class AlertMailer < ApplicationMailer
  def insight_alert(user:, insight:)
    @insight = insight
    @app_url = root_url

    I18n.with_locale(user.family.locale) do
      mail(to: user.email, subject: insight.title)
    end
  end
end
