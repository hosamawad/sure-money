require "test_helper"

class RecurringTransactionFrequencyTest < ActiveSupport::TestCase
  def setup
    @family = families(:dylan_family)
    @account = accounts(:depository)
    @family.recurring_transactions.destroy_all
  end

  # ----- Frequency date math -----

  test "calculate_next_expected_date advances weekly rows by 7 days" do
    recurring = build_recurring(frequency: "weekly", last_occurrence_date: Date.new(2026, 6, 1))

    assert_equal Date.new(2026, 6, 8), recurring.calculate_next_expected_date
  end

  test "calculate_next_expected_date advances quarterly rows by 3 months clamping the day" do
    recurring = build_recurring(frequency: "quarterly", expected_day_of_month: 31)

    assert_equal Date.new(2025, 4, 30), recurring.calculate_next_expected_date(Date.new(2025, 1, 31))
  end

  test "calculate_next_expected_date advances annual rows by 1 year handling leap day" do
    recurring = build_recurring(frequency: "annually", expected_day_of_month: 29)

    assert_equal Date.new(2025, 2, 28), recurring.calculate_next_expected_date(Date.new(2024, 2, 29))
  end

  test "calculate_next_expected_date keeps monthly end-of-month behavior" do
    recurring = build_recurring(frequency: "monthly", expected_day_of_month: 31)

    assert_equal Date.new(2025, 2, 28), recurring.calculate_next_expected_date(Date.new(2025, 1, 31))
  end

  # ----- Frequency-aware inactivity -----

  test "should_be_inactive? uses a 3-week threshold for weekly rows" do
    stale = build_recurring(frequency: "weekly", last_occurrence_date: 22.days.ago.to_date)
    fresh = build_recurring(frequency: "weekly", last_occurrence_date: 20.days.ago.to_date)

    assert stale.should_be_inactive?
    assert_not fresh.should_be_inactive?
  end

  test "should_be_inactive? uses 6 months plus 2 weeks grace for quarterly rows" do
    stale = build_recurring(frequency: "quarterly", last_occurrence_date: 7.months.ago.to_date)
    fresh = build_recurring(frequency: "quarterly", last_occurrence_date: 6.months.ago.to_date)

    assert stale.should_be_inactive?
    assert_not fresh.should_be_inactive?
  end

  test "should_be_inactive? uses 2 years plus 1 month grace for annual rows" do
    stale = build_recurring(frequency: "annually", last_occurrence_date: 26.months.ago.to_date)
    fresh = build_recurring(frequency: "annually", last_occurrence_date: 23.months.ago.to_date)

    assert stale.should_be_inactive?
    assert_not fresh.should_be_inactive?
  end

  test "manual rows keep the longer 6-month grace when the frequency window is shorter" do
    manual_weekly = build_recurring(frequency: "weekly", manual: true, last_occurrence_date: 5.months.ago.to_date)
    manual_annual = build_recurring(frequency: "annually", manual: true, last_occurrence_date: 23.months.ago.to_date)

    assert_not manual_weekly.should_be_inactive?
    assert_not manual_annual.should_be_inactive?, "annual window (2y + 1mo) must win over the manual 6-month floor"
  end

  # ----- Weekly matching window -----

  test "matching_transactions matches weekly rows by day-of-week within 1 day" do
    monday = Date.current.beginning_of_week - 2.weeks
    recurring = build_recurring(
      frequency: "weekly",
      name: "Weekly Farm Box",
      amount: 25,
      last_occurrence_date: monday
    )

    matching_sunday = create_entry(date: monday - 1.day, amount: 25, name: "Weekly Farm Box")
    matching_monday = create_entry(date: monday + 7.days, amount: 25, name: "Weekly Farm Box")
    thursday_entry = create_entry(date: monday + 3.days, amount: 25, name: "Weekly Farm Box")

    matches = recurring.matching_transactions
    assert_includes matches, matching_sunday
    assert_includes matches, matching_monday
    assert_not_includes matches, thursday_entry
  end

  # ----- Cost helpers -----

  test "monthly_estimated_cost normalizes each cadence to a monthly figure" do
    assert_in_delta 52.0, build_recurring(frequency: "weekly", amount: 12).monthly_estimated_cost.amount.to_f, 0.01
    assert_in_delta 15.99, build_recurring(frequency: "monthly", amount: 15.99).monthly_estimated_cost.amount.to_f, 0.01
    assert_in_delta 10.0, build_recurring(frequency: "quarterly", amount: 30).monthly_estimated_cost.amount.to_f, 0.01
    assert_in_delta 10.0, build_recurring(frequency: "annually", amount: 120).monthly_estimated_cost.amount.to_f, 0.01
  end

  test "annualized_cost normalizes each cadence to a yearly figure" do
    assert_in_delta 624.0, build_recurring(frequency: "weekly", amount: 12).annualized_cost.amount.to_f, 0.01
    assert_in_delta 191.88, build_recurring(frequency: "monthly", amount: 15.99).annualized_cost.amount.to_f, 0.01
    assert_in_delta 120.0, build_recurring(frequency: "quarterly", amount: 30).annualized_cost.amount.to_f, 0.01
    assert_in_delta 120.0, build_recurring(frequency: "annually", amount: 120).annualized_cost.amount.to_f, 0.01
  end

  test "cost helpers use the average amount for manual rows with variance" do
    recurring = build_recurring(
      frequency: "monthly",
      manual: true,
      amount: 90,
      expected_amount_min: 80,
      expected_amount_max: 120,
      expected_amount_avg: 100
    )

    assert_in_delta 100.0, recurring.monthly_estimated_cost.amount.to_f, 0.01
    assert_in_delta 1200.0, recurring.annualized_cost.amount.to_f, 0.01
    assert_equal "USD", recurring.monthly_estimated_cost.currency.iso_code
  end

  test "total costs sum a family-currency relation and ignore other currencies" do
    build_recurring(frequency: "monthly", amount: 10)
    build_recurring(frequency: "annually", amount: 120)
    build_recurring(frequency: "monthly", amount: 50, currency: "EUR")

    relation = @family.recurring_transactions.with_family_currency(@family)

    total_monthly = RecurringTransaction.total_monthly_cost(relation)
    assert_in_delta 20.0, total_monthly.amount.to_f, 0.01
    assert_equal "USD", total_monthly.currency.iso_code

    total_annualized = RecurringTransaction.total_annualized_cost(relation)
    assert_in_delta 240.0, total_annualized.amount.to_f, 0.01
  end

  # ----- Price helpers -----

  test "price helpers detect an increase above 5% from the two most recent occurrences" do
    recurring = build_recurring(
      frequency: "monthly",
      merchant: merchants(:netflix),
      name: nil,
      amount: 15.99,
      expected_day_of_month: 5
    )
    create_entry(date: 2.months.ago.beginning_of_month + 4.days, amount: 15.99, name: "Netflix", merchant: merchants(:netflix))
    create_entry(date: 1.month.ago.beginning_of_month + 4.days, amount: 17.99, name: "Netflix", merchant: merchants(:netflix))

    assert_equal 17.99, recurring.latest_occurrence_amount
    assert_equal 15.99, recurring.previous_occurrence_amount
    assert recurring.price_increased?
    assert_in_delta 12.51, recurring.price_increase_percent.to_f, 0.01
  end

  test "price_increased? is false for increases of 5% or less" do
    recurring = build_recurring(
      frequency: "monthly",
      name: "Gym Plus",
      amount: 100,
      expected_day_of_month: 5
    )
    create_entry(date: 2.months.ago.beginning_of_month + 4.days, amount: 100, name: "Gym Plus")
    create_entry(date: 1.month.ago.beginning_of_month + 4.days, amount: 104, name: "Gym Plus")

    assert_not recurring.price_increased?
    assert_in_delta 4.0, recurring.price_increase_percent.to_f, 0.01
  end

  test "price helpers are safe with fewer than two occurrences" do
    recurring = build_recurring(frequency: "monthly", name: "No History Yet")

    assert_nil recurring.latest_occurrence_amount
    assert_nil recurring.previous_occurrence_amount
    assert_not recurring.price_increased?
    assert_equal 0, recurring.price_increase_percent
  end

  # ----- Projections -----

  test "projected_entry exposes frequency" do
    recurring = build_recurring(frequency: "quarterly", next_expected_date: 10.days.from_now.to_date)

    assert_equal "quarterly", recurring.projected_entry.frequency
  end

  private
    def build_recurring(frequency:, **attrs)
      @family.recurring_transactions.create!({
        account: @account,
        name: "Cadence test #{frequency} #{SecureRandom.hex(3)}",
        amount: 30,
        currency: "USD",
        expected_day_of_month: 15,
        last_occurrence_date: Date.current,
        next_expected_date: 1.month.from_now.to_date,
        status: "active",
        frequency: frequency
      }.merge(attrs))
    end

    def create_entry(date:, amount:, name:, merchant: nil)
      transaction = Transaction.create!(merchant: merchant, category: categories(:food_and_drink))
      @account.entries.create!(
        date: date,
        amount: amount,
        currency: "USD",
        name: name,
        entryable: transaction
      )
    end
end
