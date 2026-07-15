require "test_helper"

class RecurringTransactionCalendarTest < ActiveSupport::TestCase
  def setup
    @family = families(:dylan_family)
    @account = accounts(:depository)
    @family.recurring_transactions.destroy_all
  end

  # ----- RecurringTransaction#occurrences_between -----

  test "occurrences_between steps a weekly series across the month" do
    recurring = build_recurring(frequency: "weekly", next_expected_date: Date.new(2026, 7, 2))

    occurrences = recurring.occurrences_between(Date.new(2026, 7, 1), Date.new(2026, 7, 31))

    assert_equal [
      Date.new(2026, 7, 2), Date.new(2026, 7, 9), Date.new(2026, 7, 16),
      Date.new(2026, 7, 23), Date.new(2026, 7, 30)
    ], occurrences
  end

  test "occurrences_between clamps a monthly 31st series to shorter months" do
    recurring = build_recurring(frequency: "monthly", expected_day_of_month: 31, next_expected_date: Date.new(2026, 1, 31))

    # Window starts after the stored next_expected_date, so it must fast-forward
    # (Jan 31 -> Feb 28, since 2026 is not a leap year) before emitting.
    occurrences = recurring.occurrences_between(Date.new(2026, 2, 1), Date.new(2026, 2, 28))

    assert_equal [ Date.new(2026, 2, 28) ], occurrences
  end

  test "occurrences_between steps a quarterly series across the year" do
    recurring = build_recurring(frequency: "quarterly", expected_day_of_month: 15, next_expected_date: Date.new(2026, 1, 15))

    occurrences = recurring.occurrences_between(Date.new(2026, 1, 1), Date.new(2026, 12, 31))

    assert_equal [
      Date.new(2026, 1, 15), Date.new(2026, 4, 15), Date.new(2026, 7, 15), Date.new(2026, 10, 15)
    ], occurrences
  end

  test "occurrences_between finds a single annual series occurrence within the year" do
    recurring = build_recurring(frequency: "annually", expected_day_of_month: 10, next_expected_date: Date.new(2026, 3, 10))

    occurrences = recurring.occurrences_between(Date.new(2026, 1, 1), Date.new(2026, 12, 31))

    assert_equal [ Date.new(2026, 3, 10) ], occurrences
  end

  test "occurrences_between finds a series starting mid-month" do
    recurring = build_recurring(frequency: "monthly", expected_day_of_month: 18, next_expected_date: Date.new(2026, 7, 18))

    occurrences = recurring.occurrences_between(Date.new(2026, 7, 1), Date.new(2026, 7, 31))

    assert_equal [ Date.new(2026, 7, 18) ], occurrences
  end

  test "occurrences_between fast-forwards a stale next_expected_date into the window" do
    recurring = build_recurring(frequency: "monthly", expected_day_of_month: 5, next_expected_date: Date.new(2025, 1, 5))

    occurrences = recurring.occurrences_between(Date.new(2026, 7, 1), Date.new(2026, 7, 31))

    assert_equal [ Date.new(2026, 7, 5) ], occurrences
  end

  test "occurrences_between returns empty when the window is entirely before next_expected_date" do
    recurring = build_recurring(frequency: "monthly", next_expected_date: Date.new(2026, 12, 25))

    assert_equal [], recurring.occurrences_between(Date.new(2026, 7, 1), Date.new(2026, 7, 31))
  end

  test "occurrences_between is bounded by the iteration cap instead of looping forever" do
    # Weekly, 3 years stale: the window is far enough away that the 60-step
    # cap is exhausted during fast-forward, so it must return safely (empty)
    # rather than hang or raise.
    recurring = build_recurring(frequency: "weekly", next_expected_date: 3.years.ago.to_date)

    occurrences = nil
    assert_nothing_raised do
      occurrences = recurring.occurrences_between(Date.current, Date.current + 30.days)
    end
    assert_equal [], occurrences
  end

  # ----- RecurringTransaction::Calendar -----

  test "Calendar groups occurrences by date for the month" do
    weekly = build_recurring(frequency: "weekly", name: "Farm Box", amount: 25, next_expected_date: Date.new(2026, 7, 2))
    monthly = build_recurring(frequency: "monthly", name: "Rent", amount: 1500, expected_day_of_month: 2, next_expected_date: Date.new(2026, 7, 2))

    calendar = RecurringTransaction::Calendar.new(@family.recurring_transactions, Date.new(2026, 7, 15))

    july_2nd = calendar.occurrences_by_date[Date.new(2026, 7, 2)]
    assert_equal 2, july_2nd.size
    assert_includes july_2nd, weekly
    assert_includes july_2nd, monthly

    # Weekly series recurs on other Thursdays in July too.
    assert calendar.occurrences_by_date.key?(Date.new(2026, 7, 9))
  end

  test "Calendar excludes inactive series" do
    build_recurring(frequency: "monthly", name: "Active Sub", next_expected_date: Date.new(2026, 7, 10))
    build_recurring(frequency: "monthly", name: "Cancelled Sub", next_expected_date: Date.new(2026, 7, 12), status: "inactive")

    calendar = RecurringTransaction::Calendar.new(@family.recurring_transactions, Date.new(2026, 7, 1))

    names = calendar.occurrences.map { |_date, series| series.name }
    assert_includes names, "Active Sub"
    assert_not_includes names, "Cancelled Sub"
  end

  test "Calendar total_expected_money sums same-currency occurrences" do
    build_recurring(frequency: "monthly", name: "Rent", amount: 1500, next_expected_date: Date.new(2026, 7, 2))
    build_recurring(frequency: "monthly", name: "Netflix", amount: 15.99, next_expected_date: Date.new(2026, 7, 5))

    calendar = RecurringTransaction::Calendar.new(@family.recurring_transactions, Date.new(2026, 7, 1))

    assert_in_delta 1515.99, calendar.total_expected_money.amount.to_f, 0.01
  end

  test "Calendar.due_this_week spans the month boundary" do
    near_month_end = build_recurring(frequency: "monthly", name: "End of Month Bill", next_expected_date: Date.new(2026, 7, 30))
    early_next_month = build_recurring(frequency: "monthly", name: "Start of Next Month Bill", expected_day_of_month: 3, next_expected_date: Date.new(2026, 8, 3))
    out_of_range = build_recurring(frequency: "monthly", name: "Later Bill", next_expected_date: Date.new(2026, 8, 20))

    due = RecurringTransaction::Calendar.due_this_week(@family.recurring_transactions, from: Date.new(2026, 7, 28))
    names = due.map { |_date, series| series.name }

    assert_includes names, near_month_end.name
    assert_includes names, early_next_month.name
    assert_not_includes names, out_of_range.name
  end

  private
    def build_recurring(frequency:, **attrs)
      @family.recurring_transactions.create!({
        account: @account,
        name: "Calendar test #{frequency} #{SecureRandom.hex(3)}",
        amount: 30,
        currency: "USD",
        expected_day_of_month: 15,
        last_occurrence_date: Date.current,
        next_expected_date: 1.month.from_now.to_date,
        status: "active",
        frequency: frequency
      }.merge(attrs))
    end
end
