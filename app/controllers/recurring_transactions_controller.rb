class RecurringTransactionsController < ApplicationController
  STATUS_TABS = %w[active inactive].freeze

  def index
    @family = Current.family

    base = @family.recurring_transactions
                  .accessible_by(Current.user)
                  .includes(:merchant, :account, :destination_account)

    @active_recurring_transactions = base.active.order(next_expected_date: :asc).to_a
    @inactive_recurring_transactions = base.inactive.order(next_expected_date: :desc).to_a
    @status_tab = STATUS_TABS.include?(params[:status]) ? params[:status] : "active"

    cost_series = @family.recurring_transactions
                         .accessible_by(Current.user)
                         .active
                         .with_family_currency(@family)
    @total_monthly_cost = RecurringTransaction.total_monthly_cost(cost_series)
    @total_annualized_cost = RecurringTransaction.total_annualized_cost(cost_series)

    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("breadcrumbs.recurring_transactions"), nil ] ]
  end

  def show
    @recurring_transaction = Current.family.recurring_transactions
                                    .accessible_by(Current.user)
                                    .includes(:merchant, :account)
                                    .find(params[:id])

    # Last ~12 real occurrences, oldest first, for the amount-history sparkline.
    @amount_history = @recurring_transaction.matching_transactions
                                            .first(12)
                                            .reverse
                                            .map { |entry| [ entry.date, entry.amount ] }
  end

  def calendar
    @month = parse_month_param(params[:month]) || Date.current.beginning_of_month

    scope = Current.family.recurring_transactions
                          .accessible_by(Current.user)
                          .includes(:merchant)

    @calendar = RecurringTransaction::Calendar.new(scope, @month)
    @due_this_week = RecurringTransaction::Calendar.due_this_week(scope)
  end

  def update_settings
    Current.family.update!(recurring_settings_params)

    respond_to do |format|
      format.html do
        flash[:notice] = t("recurring_transactions.settings_updated")
        redirect_to recurring_transactions_path
      end
    end
  end

  def identify
    count = RecurringTransaction.identify_patterns_for!(Current.family)

    respond_to do |format|
      format.html do
        flash[:notice] = t("recurring_transactions.identified", count: count)
        redirect_to recurring_transactions_path
      end
    end
  end

  def cleanup
    count = RecurringTransaction.cleanup_stale_for(Current.family)

    respond_to do |format|
      format.html do
        flash[:notice] = t("recurring_transactions.cleaned_up", count: count)
        redirect_to recurring_transactions_path
      end
    end
  end

  def toggle_status
    @recurring_transaction = Current.family.recurring_transactions.accessible_by(Current.user).find(params[:id])

    if @recurring_transaction.active?
      @recurring_transaction.mark_inactive!
      message = t("recurring_transactions.marked_inactive")
    else
      @recurring_transaction.mark_active!
      message = t("recurring_transactions.marked_active")
    end

    respond_to do |format|
      format.html do
        flash[:notice] = message
        redirect_to recurring_transactions_path
      end
    end
  end

  # Cancellation Playbooks (F-206): user has followed the cancellation guide
  # (or intends to) -- record intent and mark the row inactive so the detail
  # view can show a "verifying no further charges" state.
  def mark_as_cancelled
    @recurring_transaction = Current.family.recurring_transactions.accessible_by(Current.user).find(params[:id])
    @recurring_transaction.mark_as_cancelled!

    respond_to do |format|
      format.html do
        flash[:notice] = t("recurring_transactions.marked_as_cancelled")
        redirect_to recurring_transaction_path(@recurring_transaction)
      end
    end
  end

  def destroy
    @recurring_transaction = Current.family.recurring_transactions.accessible_by(Current.user).find(params[:id])
    @recurring_transaction.destroy!

    flash[:notice] = t("recurring_transactions.deleted")
    redirect_to recurring_transactions_path
  end

  private

    def recurring_settings_params
      { recurring_transactions_disabled: params[:recurring_transactions_disabled] == "true" }
    end

    # ?month=YYYY-MM -> beginning-of-month Date, or nil if absent/unparsable
    # (falls back to the current month).
    def parse_month_param(value)
      return nil if value.blank?
      Date.strptime(value, "%Y-%m").beginning_of_month
    rescue ArgumentError, TypeError
      nil
    end
end
