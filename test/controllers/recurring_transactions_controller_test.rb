require "test_helper"

class RecurringTransactionsControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family
    @recurring_transaction = recurring_transactions(:netflix_subscription)
    ensure_tailwind_build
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
