# Flags recurring expenses whose latest charge jumped more than 5% versus the
# occurrence before it — a merchant price increase is easy to miss buried in a
# transaction feed but obvious once the two amounts are placed side by side.
class Insight::Generators::PriceHikeGenerator < Insight::Generator
  produces "price_hike"

  # RecurringTransaction#price_increased? runs a couple of queries per row
  # (the two most recent matching occurrences), so the candidate set is bounded
  # before it's touched, and only the first MAX_INSIGHTS hikes are emitted.
  MAX_CANDIDATES = 50
  MAX_INSIGHTS = 10

  def generate
    hiked_recurring.map do |recurring|
      name = recurring.merchant&.name.presence || recurring.name
      old_amount = Money.new(recurring.previous_occurrence_amount, recurring.currency).format
      new_amount = Money.new(recurring.latest_occurrence_amount, recurring.currency).format
      percent = round(recurring.price_increase_percent, 0).to_i

      build_insight(
        insight_type: "price_hike",
        priority: "high",
        title: I18n.t("insights.titles.price_hike", name: name, percent: percent),
        template_key: "price_hike",
        facts: {
          name: name,
          old_amount: old_amount,
          new_amount: new_amount,
          percent: percent
        },
        # Only the latest amount is material: a further hike (new
        # latest_occurrence_amount) re-triggers, but re-running against the
        # same unchanged latest charge must not re-alert. Percent is a display
        # value derived from it, not an independent signal, so it's left out.
        metadata: {
          recurring_transaction_id: recurring.id,
          latest_amount: round(recurring.latest_occurrence_amount, 2)
        },
        dedup_key: "price_hike:#{recurring.id}:#{round(recurring.latest_occurrence_amount, 2)}"
      )
    end
  end

  private
    def hiked_recurring
      candidates.select(&:price_increased?).first(MAX_INSIGHTS)
    end

    def candidates
      family.recurring_transactions
        .includes(:merchant)
        .active
        .where(destination_account_id: nil)
        .where("amount > 0")
        .where("occurrence_count >= 2")
        .order(:next_expected_date)
        .limit(MAX_CANDIDATES)
    end
end
