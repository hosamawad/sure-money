# Delivers the weekly spending recap: a WeeklyRecap's figures rendered into a
# branded summary email. Sent by WeeklyRecapJob to every family user who has
# email notifications enabled. Mirrors AlertMailer's style: the mailer just
# wraps pre-computed data with a link back to the app.
class WeeklyRecapMailer < ApplicationMailer
  def recap(user:, recap:)
    @user = user
    @recap = recap
    @app_url = root_url

    I18n.with_locale(user.family.locale) do
      mail(
        to: user.email,
        subject: t(".subject", product_name: product_name, amount: @recap.spend_money.format)
      )
    end
  end
end
