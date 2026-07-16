module RecurringTransactionsHelper
  # Relative label for an upcoming charge date: "Today", "In 3 days", or the
  # absolute date once the expected date has passed (stale/inactive rows).
  def recurring_next_charge_label(recurring_transaction)
    days_until = (recurring_transaction.next_expected_date - Date.current).to_i

    if days_until.zero?
      t("recurring_transactions.next_charge.today")
    elsif days_until.positive?
      t("recurring_transactions.next_charge.in_days", count: days_until)
    else
      l(recurring_transaction.next_expected_date, format: :short)
    end
  end

  # Rounded price-hike percentage for badge display ("12" or "12.5").
  def recurring_price_increase_percent_label(recurring_transaction)
    number_with_precision(
      recurring_transaction.price_increase_percent,
      precision: 1,
      strip_insignificant_zeros: true
    )
  end

  # Amount shown for an upcoming charge (mirrors projected_entry's display
  # logic): the running average for manual rows with variance, else the fixed
  # amount. Returns Money.
  def recurring_display_amount_money(recurring_transaction)
    amount = if recurring_transaction.manual? && recurring_transaction.expected_amount_avg.present?
      recurring_transaction.expected_amount_avg
    else
      recurring_transaction.amount
    end

    Money.new(amount, recurring_transaction.currency)
  end
end
