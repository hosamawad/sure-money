# Announces a recurring charge the moment RecurringTransaction::Identifier
# first detects it, so "we noticed a new subscription" arrives while it's
# still news. Scoped to auto-detected series only: a manual row is one the
# user entered themselves, so there's nothing to "spot" for them.
class Insight::Generators::NewSubscriptionGenerator < Insight::Generator
  produces "new_subscription"

  # A pattern needs at least two occurrences before Identifier will create it
  # at all, so this is a belt-and-suspenders guard rather than the real filter
  # — the real filter is `created_at` recency below.
  MIN_OCCURRENCES = 2
  # How long a newly detected series counts as "new" for alerting purposes.
  # created_at never changes on subsequent Identifier runs (only save!'d
  # attributes do), so this window closes for good once the row ages out.
  NEW_WINDOW_DAYS = 7
  MAX_INSIGHTS = 5
  HIGH_PRIORITY_THRESHOLD = 100

  def generate
    newly_detected_recurring.map { |recurring| new_subscription_insight(recurring) }
  end

  private
    def newly_detected_recurring
      family.recurring_transactions
        .includes(:merchant)
        .active
        .where(manual: false)
        .where(destination_account_id: nil)
        .where("amount > 0")
        .where("occurrence_count >= ?", MIN_OCCURRENCES)
        .where("created_at >= ?", NEW_WINDOW_DAYS.days.ago)
        .order(created_at: :desc)
        .limit(MAX_INSIGHTS)
    end

    def new_subscription_insight(recurring)
      name = recurring.merchant&.name.presence || recurring.name
      amount = format_money(recurring.amount)

      build_insight(
        insight_type: "new_subscription",
        priority: recurring.amount >= HIGH_PRIORITY_THRESHOLD ? "high" : "medium",
        title: I18n.t("insights.titles.new_subscription", name: name),
        template_key: "new_subscription",
        facts: {
          name: name,
          amount: amount,
          frequency: I18n.t("insights.figures.frequency.#{recurring.frequency}")
        },
        # No time-varying fields: this insight is about the one-time fact
        # that the series was detected, not its ongoing schedule (that's
        # bill_upcoming's job). A later price change re-fires as price_hike,
        # not as a second "new subscription" for the same row.
        metadata: {
          recurring_transaction_id: recurring.id,
          amount: round(recurring.amount, 2),
          frequency: recurring.frequency
        },
        # Stable per row: fires exactly once for the lifetime of this
        # RecurringTransaction, same shape as subscription_audit's dedup_key.
        dedup_key: "new_subscription:#{recurring.id}"
      )
    end
end
