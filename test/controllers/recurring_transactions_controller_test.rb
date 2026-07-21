require "test_helper"

class RecurringTransactionsControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family
    @recurring_transaction = recurring_transactions(:netflix_subscription)
    ensure_tailwind_build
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

  test "show renders the cancellation playbook for a known merchant" do
    get recurring_transaction_url(@recurring_transaction)

    assert_response :success
    assert_includes response.body, "https://www.netflix.com/cancelplan"
  end

  test "show renders a graceful fallback for an unrecognized merchant" do
    unknown = @family.recurring_transactions.create!(
      name: "Local Corner Store",
      amount: 9.99,
      currency: "USD",
      expected_day_of_month: 10,
      last_occurrence_date: 1.month.ago.to_date,
      next_expected_date: 1.month.from_now.to_date,
      status: "active",
      frequency: "monthly"
    )

    get recurring_transaction_url(unknown)

    assert_response :success
    assert_includes response.body, "Local Corner Store cancel subscription"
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

  test "index renders headline stats over active family-currency series" do
    get recurring_transactions_path

    assert_response :success
    # Only the active netflix subscription counts: 15.99/mo, 191.88/yr
    assert_select "#recurring-total-monthly-cost", text: /15\.99/
    assert_select "#recurring-total-annualized-cost", text: /191\.88/
  end

  test "index defaults to the active tab" do
    get recurring_transactions_path

    assert_response :success

    active_panel = css_select("[role='tabpanel'][data-id='active']").first
    inactive_panel = css_select("[role='tabpanel'][data-id='inactive']").first

    assert_not_includes active_panel["class"].to_s.split, "hidden"
    assert_includes inactive_panel["class"].to_s.split, "hidden"
    assert_match "Netflix", active_panel.to_html
  end

  test "index respects status filter param" do
    get recurring_transactions_path(status: "inactive")

    assert_response :success

    active_panel = css_select("[role='tabpanel'][data-id='active']").first
    inactive_panel = css_select("[role='tabpanel'][data-id='inactive']").first

    assert_includes active_panel["class"].to_s.split, "hidden"
    assert_not_includes inactive_panel["class"].to_s.split, "hidden"
    assert_match "Amazon", inactive_panel.to_html
  end

  test "index shows price increase badge when latest charge is higher" do
    previous_date = 1.month.ago.to_date.change(day: 5)
    latest_date = Date.current.change(day: 5)

    create_transaction(account: accounts(:depository), name: "Netflix", amount: 15.99, date: previous_date, merchant: merchants(:netflix))
    create_transaction(account: accounts(:depository), name: "Netflix", amount: 19.99, date: latest_date, merchant: merchants(:netflix))

    get recurring_transactions_path

    assert_response :success
    assert_match "+25%", response.body
  end

  test "index renders empty state when no recurring transactions exist" do
    @family.recurring_transactions.destroy_all

    get recurring_transactions_path

    assert_response :success
    assert_match I18n.t("recurring_transactions.empty.title"), response.body
  end

  test "index renders enable toggle when feature is disabled" do
    @family.update!(recurring_transactions_disabled: true)

    get recurring_transactions_path

    assert_response :success
    assert_select "#recurring-total-monthly-cost", count: 0
    assert_match I18n.t("recurring_transactions.settings.enable_label"), response.body
  end

  test "toggle_status flips between active and inactive" do
    post toggle_status_recurring_transaction_path(@recurring_transaction)

    assert_redirected_to recurring_transactions_path
    assert @recurring_transaction.reload.inactive?

    post toggle_status_recurring_transaction_path(@recurring_transaction)

    assert @recurring_transaction.reload.active?
  end

  test "mark_as_cancelled sets the row inactive and records the request timestamp" do
    assert_nil @recurring_transaction.cancellation_requested_at

    post mark_as_cancelled_recurring_transaction_path(@recurring_transaction)

    assert_redirected_to recurring_transaction_path(@recurring_transaction)
    @recurring_transaction.reload
    assert @recurring_transaction.inactive?
    assert_not_nil @recurring_transaction.cancellation_requested_at
  end

  test "mark_as_cancelled rejects another family's series" do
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

    post mark_as_cancelled_recurring_transaction_path(other)

    assert_response :not_found
  end

  test "destroy removes the recurring transaction" do
    assert_difference "RecurringTransaction.count", -1 do
      delete recurring_transaction_path(@recurring_transaction)
    end

    assert_redirected_to recurring_transactions_path
  end

  test "update_settings toggles the family flag" do
    patch update_settings_recurring_transactions_path, params: { recurring_transactions_disabled: "true" }

    assert_redirected_to recurring_transactions_path
    assert @family.reload.recurring_transactions_disabled?
  end

  test "identify and cleanup redirect back to index" do
    post identify_recurring_transactions_path
    assert_redirected_to recurring_transactions_path

    post cleanup_recurring_transactions_path
    assert_redirected_to recurring_transactions_path
  end
end
