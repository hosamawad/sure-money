require "test_helper"

class RecurringTransactionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:family_admin)
    @family = families(:dylan_family)
    @recurring_transaction = recurring_transactions(:netflix_subscription)
  end

  test "gets index" do
    get recurring_transactions_url

    assert_response :success
  end

  test "gets calendar for the current month" do
    get calendar_recurring_transactions_url

    assert_response :success
    assert_includes response.body, I18n.l(Date.current.beginning_of_month, format: :month_year)
  end

  test "calendar respects the month param" do
    get calendar_recurring_transactions_url(month: "2026-03")

    assert_response :success
    assert_includes response.body, I18n.l(Date.new(2026, 3, 1), format: :month_year)
  end

  test "calendar falls back to the current month for a malformed month param" do
    get calendar_recurring_transactions_url(month: "not-a-month")

    assert_response :success
    assert_includes response.body, I18n.l(Date.current.beginning_of_month, format: :month_year)
  end

  test "calendar shows this family's series but not another family's" do
    # Pin the fixture's occurrence inside the displayed (current) month.
    @recurring_transaction.update!(next_expected_date: Date.current)

    other_family = families(:empty)
    other_family.recurring_transactions.create!(
      name: "Other Family Gym",
      amount: 45,
      currency: "USD",
      expected_day_of_month: 15,
      last_occurrence_date: 1.month.ago.to_date,
      next_expected_date: Date.current.beginning_of_month + 14.days,
      status: "active",
      frequency: "monthly"
    )

    get calendar_recurring_transactions_url

    assert_response :success
    assert_includes response.body, @recurring_transaction.merchant.name
    assert_not_includes response.body, "Other Family Gym"
  end

  test "gets show" do
    get recurring_transaction_url(@recurring_transaction)

    assert_response :success
    assert_includes response.body, @recurring_transaction.merchant.name
  end

  test "show rejects another family's series" do
    other_family = families(:empty)
    other = other_family.recurring_transactions.create!(
      name: "Other Family Gym",
      amount: 45,
      currency: "USD",
      expected_day_of_month: 15,
      last_occurrence_date: 1.month.ago.to_date,
      next_expected_date: 1.month.from_now.to_date,
      status: "active",
      frequency: "monthly"
    )

    get recurring_transaction_url(other)

    assert_response :not_found
  end
end
