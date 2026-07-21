require "test_helper"

class BudgetsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:family_admin)

    @budget = budgets(:one)
    @family = @budget.family
  end

  test "show groups categories into fixed, flex, and non_monthly buckets" do
    fixed_category = Category.create!(name: "Rent controller test", family: @family, color: "#111111", budget_bucket: "fixed")
    non_monthly_category = Category.create!(name: "Registration controller test", family: @family, color: "#222222", budget_bucket: "non_monthly")

    BudgetCategory.create!(budget: @budget, category: fixed_category, budgeted_spending: 100, currency: "USD")
    BudgetCategory.create!(budget: @budget, category: non_monthly_category, budgeted_spending: 50, currency: "USD")

    get budget_url(@budget)

    assert_response :success
    assert_select "*", text: /Fixed/
    assert_select "*", text: /Flex/
    assert_select "*", text: /Non-monthly/
  end

  test "show renders the flex left to spend headline for an initialized budget" do
    get budget_url(@budget)

    assert_response :success
    assert_select "*", text: /Flex left to spend/
  end
end
