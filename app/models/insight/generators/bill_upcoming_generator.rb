# Pre-charge nudge for recurring expenses about to hit an account, so a debit
# never surprises someone with a tight balance. Fires once per billing cycle:
# the dedup_key is scoped to the specific expected date, so the same upcoming
# charge alerts exactly once and the next cycle's date opens a new dedup slot.
class Insight::Generators::BillUpcomingGenerator < Insight::Generator
  produces "bill_upcoming"

  WINDOW_DAYS = 3
  MAX_INSIGHTS = 10
  # Known limitation: family-currency-scale threshold, same simplification
  # SubscriptionAuditGenerator/IdleCashGenerator make — a foreign-currency
  # recurring row is compared against this raw number without FX conversion.
  HIGH_PRIORITY_THRESHOLD = 100

  def generate
    upcoming_recurring.map do |recurring|
      name = recurring.merchant&.name.presence || recurring.name
      amount = Money.new(recurring.amount, recurring.currency).format
      days_until = (recurring.next_expected_date - Date.current).to_i

      build_insight(
        insight_type: "bill_upcoming",
        priority: recurring.amount >= HIGH_PRIORITY_THRESHOLD ? "high" : "medium",
        title: I18n.t("insights.titles.bill_upcoming", name: name, amount: amount, count: days_until),
        template_key: "bill_upcoming",
        facts: {
          name: name,
          amount: amount,
          date: I18n.l(recurring.next_expected_date),
          days_until: days_until
        },
        # days_until is deliberately left out of metadata: it counts down every
        # night as the date approaches, and metadata drift would rewrite the
        # body and resurrect a dismissal for an insight whose signal (this
        # bill, this cycle) hasn't actually changed.
        metadata: {
          recurring_transaction_id: recurring.id,
          amount: round(recurring.amount, 2),
          expected_on: recurring.next_expected_date.iso8601
        },
        dedup_key: "bill_upcoming:#{recurring.id}:#{recurring.next_expected_date.iso8601}"
      )
    end
  end

  private
    def upcoming_recurring
      family.recurring_transactions
        .includes(:merchant)
        .active
        .where(destination_account_id: nil)
        .where("amount > 0")
        .where(next_expected_date: Date.current..WINDOW_DAYS.days.from_now.to_date)
        .order(:next_expected_date)
        .limit(MAX_INSIGHTS)
    end
end
