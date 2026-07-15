class RecurringTransactionsController < ApplicationController
  layout "settings"

  def index
    @recurring_transactions = Current.family.recurring_transactions
                                    .accessible_by(Current.user)
                                    .includes(:merchant)
                                    .order(status: :asc, next_expected_date: :asc)
    @family = Current.family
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
