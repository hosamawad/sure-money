class RecurringTransaction
  # Projects a family-scoped relation of recurring series onto a single
  # calendar month, for the bill calendar view. All date math is delegated
  # to RecurringTransaction#occurrences_between so it lives in exactly one
  # place; this class is just the family-level fan-out + grouping.
  class Calendar
    attr_reader :relation, :month

    # relation: a RecurringTransaction relation, already scoped to the
    #   viewing user's family + accessible accounts (e.g.
    #   Current.family.recurring_transactions.accessible_by(Current.user)).
    # month: any Date/Time within the target month (defaults to today).
    def initialize(relation, month = Date.current)
      @relation = relation
      @month = month.to_date.beginning_of_month
    end

    def range_start
      month
    end

    def range_end
      month.end_of_month
    end

    # Full weeks covering the month (padded to whole weeks on both ends,
    # using the app-wide beginning_of_week), as an array of 7-element arrays
    # of Dates -- the rows of the month grid.
    def weeks
      (month.beginning_of_week..range_end.end_of_week).to_a.each_slice(7).to_a
    end

    # Date => [RecurringTransaction, ...] for every day in the month that has
    # at least one expected charge. Inactive series are excluded -- they have
    # no meaningful future occurrences to project.
    def occurrences_by_date
      @occurrences_by_date ||= occurrences.each_with_object(Hash.new { |h, k| h[k] = [] }) do |(date, series), grouped|
        grouped[date] << series
      end
    end

    # Flat [ [date, series], ... ] pairs across the month, sorted by date.
    def occurrences
      @occurrences ||= relation.active.flat_map do |series|
        series.occurrences_between(range_start, range_end).map { |date| [ date, series ] }
      end.sort_by(&:first)
    end

    # Total expected charges for the month, in the relation's dominant
    # currency. Mirrors RecurringTransaction.sum_normalized_costs: mixing
    # currencies would need per-occurrence FX conversion, so occurrences in a
    # different currency than the first one seen are ignored rather than
    # silently corrupting the total.
    def total_expected_money
      return Money.new(0, Money.default_currency.iso_code) if occurrences.empty?

      currency = occurrences.first.last.currency
      total = occurrences.sum(BigDecimal("0")) do |_date, series|
        series.currency == currency ? series.calendar_amount : 0
      end
      Money.new(total, currency)
    end

    # [ [date, series], ... ] for the next 7 days (today inclusive), for the
    # "Due this week" list. Independent of the displayed month -- spans the
    # month boundary itself via occurrences_between's arbitrary date window,
    # so it's correct even when "today" falls near the end of the month.
    def self.due_this_week(relation, from: Date.current)
      range_end = from + 6.days

      relation.active.flat_map do |series|
        series.occurrences_between(from, range_end).map { |date| [ date, series ] }
      end.sort_by(&:first)
    end
  end
end
