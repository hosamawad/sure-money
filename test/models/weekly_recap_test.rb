require "test_helper"

class WeeklyRecapTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @period = Period.custom(start_date: 7.days.ago.to_date, end_date: Date.current)
    @recap = WeeklyRecap.new(@family, @period)
  end

  test "computes total spend for the period" do
    # Fixture entries dated within the last 7 days: $10 Starbucks (Food & Drink)
    # plus the $100 "transfer_out" entry, whose fixture `kind` isn't one of
    # Transaction::BUDGET_EXCLUDED_KINDS so IncomeStatement counts it as spend.
    assert_equal 110, @recap.spend_money.amount
    assert_equal "USD", @recap.spend_money.currency.iso_code
  end

  test "top categories includes the fixture spend, parent categories only" do
    top = @recap.top_categories

    assert top.any?
    food_and_drink = top.find { |cs| cs.category.name == "Food & Drink" }
    assert food_and_drink.present?
    assert_equal 10, food_and_drink.total_money.amount
    assert top.size <= WeeklyRecap::TOP_CATEGORIES_LIMIT
    assert top.none? { |cs| cs.category.subcategory? }
  end

  test "upcoming bills counts and sums recurring transactions due within 7 days" do
    family = Family.create!(name: "Recap Family")
    account = family.accounts.create!(name: "Checking", accountable: Depository.new, balance: 100, currency: "USD")

    due_soon = RecurringTransaction.create!(
      family: family, account: account, name: "Netflix", amount: 15, currency: "USD",
      expected_day_of_month: Date.current.day, status: "active", occurrence_count: 1,
      last_occurrence_date: 1.month.ago.to_date, next_expected_date: 3.days.from_now.to_date
    )
    due_later = RecurringTransaction.create!(
      family: family, account: account, name: "Annual renewal", amount: 100, currency: "USD",
      expected_day_of_month: Date.current.day, status: "active", occurrence_count: 1,
      last_occurrence_date: 1.year.ago.to_date, next_expected_date: 20.days.from_now.to_date
    )

    recap = WeeklyRecap.new(family)

    assert_equal 1, recap.upcoming_bills_count
    assert_equal 15, recap.upcoming_bills_total_money.amount
    assert_equal [ "Netflix" ], recap.upcoming_bills.map(&:name)
    assert_not_includes recap.upcoming_bills.map(&:name), "Annual renewal"
  end

  test "recent insights includes only high-priority insights generated in the last 7 days" do
    recent_high = insights(:cash_flow_warning)
    assert recent_high.priority_high?

    old_high = @family.insights.create!(
      insight_type: "spending_anomaly",
      priority: "high",
      status: "active",
      title: "Old high priority insight",
      body: "This is stale.",
      dedup_key: "spending_anomaly:old:test",
      generated_at: 30.days.ago
    )

    medium_priority = insights(:spending_anomaly_dining)
    assert_not medium_priority.priority_high?

    recap = WeeklyRecap.new(@family)

    assert_includes recap.recent_insights, recent_high
    assert_not_includes recap.recent_insights, old_high
    assert_not_includes recap.recent_insights, medium_priority
    assert recap.any_recent_insights?
  end

  test "no recent insights when family has none" do
    family = families(:empty)
    recap = WeeklyRecap.new(family)

    assert_empty recap.recent_insights
    assert_not recap.any_recent_insights?
  end
end
