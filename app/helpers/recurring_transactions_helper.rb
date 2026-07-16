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
end
