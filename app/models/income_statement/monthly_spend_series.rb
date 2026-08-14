# Net spend per month: charges minus refunds, signed amounts summed directly so a
# refund cancels its charge. Excludes transfers (every TRANSFER_KIND, so credit-card
# payments and brokerage contributions can't be double counted against the spending
# they already paid for), income, excluded entries, pending transactions, and any
# account that isn't a cash or credit-card account.
#
# Deliberately NOT the same as IncomeStatement#expense_totals: that nets per category
# and drops a category entirely when it nets negative. This sums the whole month so a
# category that nets negative (e.g. resale proceeds booked against Shopping) still
# drags the month down, which is what RocketMoney does and what the reconciliation
# against it is calibrated to.
#
# Used by the dashboard's "Spend by month" bar chart.
class IncomeStatement::MonthlySpendSeries
  MonthlyAmount = Data.define(:month, :month_formatted, :amount, :start_date, :end_date)

  # Cash + credit only. Investment/loan/property accounts hold trades and valuation
  # movements that aren't spending.
  SPENDABLE_ACCOUNT_TYPES = %w[Depository CreditCard].freeze

  # Transfers of every flavour, plus one_time. Anything here moves money between the
  # user's own accounts and would double count against the real purchase.
  NON_SPEND_KINDS = (Transaction::TRANSFER_KINDS + %w[one_time]).uniq.freeze

  def initialize(family, months: 12, account_ids: nil)
    @family = family
    @months = months
    @account_ids = account_ids
  end

  def call
    return [] if @account_ids&.empty?

    totals = ActiveRecord::Base.connection.select_all(sanitized_query_sql).each_with_object({}) do |row, acc|
      acc[row["period"].to_date] = row["total"].to_d
    end

    calendar_months.map do |month_start|
      # Not clamped at zero: a month where refunds and resale proceeds outrun charges
      # is genuinely negative, and hiding it behind a $0 bar would misreport the month.
      net_spend = totals[month_start] || 0.to_d

      MonthlyAmount.new(
        month: month_start.iso8601,
        month_formatted: month_start.strftime("%b %Y"),
        amount: net_spend,
        start_date: month_start.iso8601,
        end_date: month_start.end_of_month.iso8601
      )
    end
  end

  private
    def calendar_months
      start_month = @months.months.ago.to_date.beginning_of_month
      (0...@months).map { |i| start_month + i.months }
    end

    def sanitized_query_sql
      ActiveRecord::Base.sanitize_sql_array([ query_sql, sql_params ])
    end

    def sql_params
      params = {
        target_currency: @family.currency,
        family_id: @family.id,
        start_date: @months.months.ago.to_date.beginning_of_month
      }

      ids = @family.tax_advantaged_account_ids
      params[:tax_advantaged_account_ids] = ids if ids.present?

      params
    end

    def non_spend_kinds_sql
      @non_spend_kinds_sql ||= NON_SPEND_KINDS.map { |k| ActiveRecord::Base.connection.quote(k) }.join(", ")
    end

    def spendable_account_types_sql
      SPENDABLE_ACCOUNT_TYPES.map { |t| ActiveRecord::Base.connection.quote(t) }.join(", ")
    end

    # Income lands in the same entries table as spending, separated only by sign, so
    # without this a paycheck would cancel out a month of purchases.
    def exclude_income_categories_sql
      ids = @family.categories.where(name: "Income").pluck(:id)
      return "" if ids.empty?
      ActiveRecord::Base.sanitize_sql([ "AND (t.category_id IS NULL OR t.category_id NOT IN (?))", ids ])
    end

    def pending_providers_sql
      Transaction.pending_providers_sql("t")
    end

    def exclude_tax_advantaged_sql
      ids = @family.tax_advantaged_account_ids
      return "" if ids.empty?
      "AND a.id NOT IN (:tax_advantaged_account_ids)"
    end

    def scope_to_account_ids_sql
      return "" if @account_ids.nil?
      ActiveRecord::Base.sanitize_sql([ "AND a.id IN (?)", @account_ids ])
    end

    def query_sql
      <<~SQL
        SELECT
          date_trunc('month', ae.date) as period,
          SUM(ae.amount * COALESCE(er.rate, 1)) as total
        FROM transactions t
        JOIN entries ae ON ae.entryable_id = t.id AND ae.entryable_type = 'Transaction'
        JOIN accounts a ON a.id = ae.account_id
        LEFT JOIN exchange_rates er ON (
          er.date = ae.date AND
          er.from_currency = ae.currency AND
          er.to_currency = :target_currency
        )
        WHERE a.family_id = :family_id
          AND t.kind NOT IN (#{non_spend_kinds_sql})
          AND a.accountable_type IN (#{spendable_account_types_sql})
          AND ae.excluded = false
          AND a.exclude_from_reports = false
          AND ae.date >= :start_date
          #{exclude_income_categories_sql}
          #{pending_providers_sql}
          #{exclude_tax_advantaged_sql}
          #{scope_to_account_ids_sql}
        GROUP BY period
      SQL
    end
end
