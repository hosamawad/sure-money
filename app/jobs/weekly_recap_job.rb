# Mirrors GenerateInsightsJob's fan-out shape.
#
# Without args (cron, Monday mornings): fans out one job per family.
# With family_id: builds that family's WeeklyRecap and emails it to each
# family user, gated on the family's existing `notify_by_email` flag (the
# same P0 preference AlertMailer/Insight::Deliverer already use). We
# deliberately did NOT add a dedicated `weekly_recap_enabled` column: the
# recap is a lower-urgency restatement of the same "email me about my
# finances" preference the alert emails already gate on, so a second toggle
# would just be two switches doing one job. If a future need arises for
# separate per-notification-type preferences, that's owned by the
# notifications settings page, not this job.
class WeeklyRecapJob < ApplicationJob
  queue_as :scheduled
  sidekiq_options lock: :until_executed, on_conflict: :log

  def perform(family_id: nil)
    if family_id.present?
      send_for_family(family_id)
    else
      fan_out
    end
  end

  private
    def fan_out
      Family.find_each do |family|
        WeeklyRecapJob.perform_later(family_id: family.id)
      rescue => e
        Rails.logger.error("Failed to enqueue weekly recap for family #{family.id}: #{e.message}")
      end
    end

    def send_for_family(family_id)
      family = Family.find_by(id: family_id)
      return unless family
      return unless family.notify_by_email?
      return if family.accounts.none?

      with_advisory_lock(family_id) do
        I18n.with_locale(family.locale) do
          recap = WeeklyRecap.new(family)

          # deliver_now, not deliver_later: WeeklyRecap is a plain data object
          # (not an ActiveRecord model), so it has no GlobalID for ActiveJob
          # to serialize into a mailer job's arguments. We're already inside
          # a background job, so sending synchronously here doesn't block
          # anything user-facing -- it just means one family's batch of
          # recap emails is delivered as part of this job's own execution.
          family.users.each do |user|
            WeeklyRecapMailer.recap(user: user, recap: recap).deliver_now
          end
        end
      end
    end

    def with_advisory_lock(family_id)
      lock_key = advisory_lock_key(family_id)
      acquired = ActiveRecord::Base.connection.select_value(
        ActiveRecord::Base.sanitize_sql_array([ "SELECT pg_try_advisory_lock(?)", lock_key ])
      )

      unless acquired
        Rails.logger.warn("Skipped weekly recap for family #{family_id}: advisory lock unavailable")
        return
      end

      begin
        yield
      ensure
        ActiveRecord::Base.connection.execute(
          ActiveRecord::Base.sanitize_sql_array([ "SELECT pg_advisory_unlock(?)", lock_key ])
        )
      end
    end

    # Distinct lock namespace from GenerateInsightsJob's ("generate_insights:")
    # so the two jobs never contend for the same advisory lock key on a family
    # that happens to run both around the same time.
    def advisory_lock_key(family_id)
      Digest::MD5.hexdigest("weekly_recap:#{family_id}").to_i(16) % (2**62)
    end
end
