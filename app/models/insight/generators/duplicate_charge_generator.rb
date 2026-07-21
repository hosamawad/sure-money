# Flags a merchant/name charge that hit the same account for the same amount
# twice within a few days — the classic accidental double-swipe or a
# retried payment that actually posted twice. Deliberately narrower than
# RecurringTransaction::Identifier's cadence classification: a real recurring
# bill (already tracked as an active RecurringTransaction) is excluded so this
# generator only speaks up for charges nobody has already explained.
class Insight::Generators::DuplicateChargeGenerator < Insight::Generator
  produces "duplicate_charge"

  # How far back to look for candidate entries. Short on purpose: a duplicate
  # charge is only actionable while a refund/dispute is still realistic.
  LOOKBACK_DAYS = 14
  # Max gap between two charges to look like the same accidental swipe rather
  # than an independent, coincidentally same-amount purchase.
  WINDOW_DAYS = 3
  MAX_INSIGHTS = 5
  HIGH_PRIORITY_THRESHOLD = 100

  def generate
    duplicate_candidates.first(MAX_INSIGHTS).map { |candidate| duplicate_insight(candidate) }
  end

  private
    def duplicate_candidates
      grouped_entries.filter_map do |(account_id, merchant_id, name, amount, currency), entries|
        next if entries.size < 2

        pair = closest_pair_within_window(entries)
        next unless pair
        next if explained_by_recurring?(account_id: account_id, merchant_id: merchant_id, name: name, amount: amount)

        { account_id: account_id, merchant_id: merchant_id, name: name, amount: amount,
          currency: currency, first_entry: pair.first, second_entry: pair.second }
      end.sort_by { |c| -c[:amount] }
    end

    # Mirrors RecurringTransaction::Identifier's grouping: merchant identity
    # takes precedence over free-text name, and amount/currency/account scope
    # the group to charges that would actually look identical to a user.
    def grouped_entries
      recent_entries.group_by do |entry|
        merchant_id = entry.read_attribute("transaction_merchant_id")
        [ entry.account_id, merchant_id, merchant_id.present? ? nil : entry.name, entry.amount.round(2), entry.currency ]
      end
    end

    def recent_entries
      family.entries
        .joins("INNER JOIN transactions ON transactions.id = entries.entryable_id")
        .where(entryable_type: "Transaction")
        .where("entries.date >= ?", LOOKBACK_DAYS.days.ago.to_date)
        .where("entries.amount > 0")
        .where.not("transactions.kind": Transaction::TRANSFER_KINDS)
        .select("entries.id, entries.date, entries.amount, entries.currency, entries.account_id, entries.name, transactions.merchant_id AS transaction_merchant_id")
        .to_a
    end

    Pair = Struct.new(:first, :second)

    # Sorted-by-date entries; the first adjacent pair within WINDOW_DAYS is
    # the accidental-looking duplicate (adjacent pairs always have the
    # smallest possible gap, so there's no need to check every combination).
    def closest_pair_within_window(entries)
      sorted = entries.sort_by(&:date)
      sorted.each_cons(2) do |a, b|
        gap = (b.date - a.date).to_i
        return Pair.new(a, b) if gap <= WINDOW_DAYS
      end
      nil
    end

    # A known recurring series (even one whose cadence occasionally lands a
    # few days early/late) already has the user's attention via
    # bill_upcoming/subscription_audit/price_hike, so it's excluded here
    # rather than double-alerted as a "duplicate".
    def explained_by_recurring?(account_id:, merchant_id:, name:, amount:)
      recurring_transactions_index.any? do |recurring|
        next false unless recurring.account_id == account_id
        next false unless (merchant_id.present? && recurring.merchant_id == merchant_id) ||
                           (merchant_id.blank? && recurring.merchant_id.blank? && recurring.name == name)

        if recurring.manual? && recurring.has_amount_variance?
          amount.between?(recurring.expected_amount_min, recurring.expected_amount_max)
        else
          recurring.amount == amount
        end
      end
    end

    def recurring_transactions_index
      @recurring_transactions_index ||= family.recurring_transactions.active.where(destination_account_id: nil).to_a
    end

    def duplicate_insight(candidate)
      name = display_name(candidate)
      amount_display = format_money(candidate[:amount])
      gap_days = (candidate[:second_entry].date - candidate[:first_entry].date).to_i

      build_insight(
        insight_type: "duplicate_charge",
        priority: candidate[:amount] >= HIGH_PRIORITY_THRESHOLD ? "high" : "medium",
        title: I18n.t("insights.titles.duplicate_charge", name: name, amount: amount_display),
        template_key: "duplicate_charge",
        facts: {
          name: name,
          amount: amount_display,
          first_date: I18n.l(candidate[:first_entry].date),
          second_date: I18n.l(candidate[:second_entry].date),
          gap_days: gap_days
        },
        # Keyed on the two concrete entry ids so re-running the generator
        # against the same unresolved pair every night doesn't rewrite the
        # body or resurrect a dismissal; a third close charge (a new pair)
        # opens a new dedup slot.
        metadata: {
          account_id: candidate[:account_id],
          entry_ids: [ candidate[:first_entry].id, candidate[:second_entry].id ].sort,
          amount: round(candidate[:amount], 2)
        },
        dedup_key: "duplicate_charge:#{[ candidate[:first_entry].id, candidate[:second_entry].id ].sort.join('-')}"
      )
    end

    def display_name(candidate)
      return candidate[:first_entry].name if candidate[:merchant_id].blank?

      Merchant.find_by(id: candidate[:merchant_id])&.name || candidate[:first_entry].name
    end
end
