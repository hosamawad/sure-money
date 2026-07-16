module RecurringTransactionsHelper
  # "x1,y1 x2,y2 ..." polyline points for the amount-history sparkline.
  # amounts: numeric array, oldest first. Coordinates fill the given
  # width/height with a small inset so the stroke isn't clipped at the edges.
  def sparkline_points(amounts, width: 240, height: 48, inset: 4)
    return "" if amounts.size < 2

    values = amounts.map { |amount| amount.to_f.abs }
    min, max = values.minmax
    span = max - min
    x_step = (width - inset * 2).to_f / (values.size - 1)

    values.each_with_index.map do |value, index|
      x = inset + index * x_step
      # Flat series renders as a midline rather than dividing by zero.
      y = span.zero? ? height / 2.0 : inset + (height - inset * 2) * (1 - (value - min) / span)
      "#{x.round(2)},#{y.round(2)}"
    end.join(" ")
  end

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
