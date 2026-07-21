# Pushes qualifying insights out of the app — email to every family member
# and/or an ntfy push — according to the family's notification settings.
# Called by GenerateInsightsJob after each nightly upsert.
#
# `delivered_at` is the idempotence guard: only nil rows are delivered, and
# every row is stamped after the attempt regardless of channel success, so a
# flaky SMTP server or ntfy outage can never turn into a nightly retry storm.
# upsert_insights resets the stamp to nil on a material change, which is what
# makes refreshed numbers redeliver.
class Insight::Deliverer
  # Insight types urgent enough to interrupt someone out of the app; the
  # calmer observational types stay in-feed only.
  DELIVERABLE_TYPES = %w[spending_anomaly cash_flow_warning bill_upcoming price_hike stale_sync duplicate_charge new_subscription].freeze

  # Insight priorities → ntfy priority header values (https://docs.ntfy.sh/publish/#message-priority).
  NTFY_PRIORITIES = { "high" => "high", "medium" => "default", "low" => "low" }.freeze

  def initialize(family)
    @family = family
  end

  def deliver(insights)
    return unless email_enabled? || ntfy_enabled?

    # Quiet hours only hold back the out-of-app push/email; the insight
    # already exists in the feed (upsert_insights created/refreshed the row
    # before Deliverer ever runs), and leaving `delivered_at` nil is exactly
    # what lets the next nightly run outside the window pick it up.
    return if family.quiet_hours_active?

    deliverable = insights.select do |insight|
      DELIVERABLE_TYPES.include?(insight.insight_type) &&
        insight.delivered_at.nil? &&
        family.notifies_insight_type?(insight.insight_type)
    end

    deliverable.each do |insight|
      deliver_email(insight) if email_enabled?
      deliver_ntfy(insight) if ntfy_enabled?
      insight.update!(delivered_at: Time.current)
    end
  end

  private
    attr_reader :family

    def email_enabled?
      family.notify_by_email?
    end

    def ntfy_enabled?
      family.notify_by_ntfy? && family.ntfy_topic.present?
    end

    def deliver_email(insight)
      family.users.each do |user|
        AlertMailer.insight_alert(user: user, insight: insight).deliver_later
      end
    end

    def deliver_ntfy(insight)
      Notification::Ntfy.new(
        topic: family.ntfy_topic,
        server_url: family.ntfy_server_url
      ).publish(
        title: insight.title,
        message: insight.body,
        priority: NTFY_PRIORITIES.fetch(insight.priority, "default"),
        tags: insight.insight_type
      )
    end
end
