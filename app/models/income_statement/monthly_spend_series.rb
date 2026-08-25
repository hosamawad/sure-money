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
# Reports the same three series RocketMoney's Spending screen does -- income, bills
# & utilities, and everything else as "spending" -- because that split is what makes
# the two reconcile. Rolling bills into spending is defensible but leaves Sure
# permanently ~$750-1,090/mo above RM with no way to tell error from definition.
#
# Used by the dashboard's "Spend by month" bar chart.
class IncomeStatement::MonthlySpendSeries
  MonthlyAmount = Data.define(:month, :month_formatted, :amount, :income,
                              :bills_utilities, :start_date, :end_date)

  # Cash + credit only. Investment/loan/property accounts hold trades and valuation
  # movements that aren't spending.
  SPENDABLE_ACCOUNT_TYPES = %w[Depository CreditCard].freeze

  # Transfers of every flavour, plus one_time. Anything here moves money between the
  # user's own accounts and would double count against the real purchase.
  NON_SPEND_KINDS = (Transaction::TRANSFER_KINDS + %w[one_time]).uniq.freeze

  # Recurring household bills, reported separately from discretionary spending.
  # Insurance sits here because RocketMoney files it under Bills & Utilities, and
  # splitting it out would put the two permanently out of step.
  BILLS_CATEGORY_NAMES = [ "Utilities", "Insurance" ].freeze

  INCOME_CATEGORY_NAMES = [ "Income" ].freeze

  def initialize(family, months: 12, account_ids: nil)
    @family = family
    @months = months
    @account_ids = account_ids
  end

  def call
    return [] if @account_ids&.empty?

    totals = Hash.new { |h, k| h[k] = Hash.new(0.to_d) }
    ActiveRecord::Base.connection.select_all(sanitized_query_sql).each do |row|
      totals[row["period"].to_date][row["series"]] = row["total"].to_d
    end

    calendar_months.map do |month_start|
      row = totals[month_start]
      # Not clamped at zero: a month where refunds and resale proceeds outrun charges
      # is genuinely negative, and hiding it behind a $0 bar would misreport the month.
      net_spend = row["spending"]
      # Income is stored negative (outflow-positive convention); flip it so the chart
      # and the tooltip both read as a plain positive amount earned.
      income = -row["income"]
      bills = row["bills"]

      MonthlyAmount.new(
        month: month_start.iso8601,
        month_formatted: month_start.strftime("%b %Y"),
        amount: net_spend,
        income: income,
        bills_utilities: bills,
        start_date: month_start.iso8601,
        end_date: month_start.end_of_month.iso8601
      )
    end
  end

  private
    # The window ENDS with the current month. Using `@months.months.ago` as the start
    # produced a series that stopped at last month, so the month being lived in never
    # appeared on the chart.
    def calendar_months
      start_month = (@months - 1).months.ago.to_date.beginning_of_month
      (0...@months).map { |i| start_month + i.months }
    end

    def sanitized_query_sql
      ActiveRecord::Base.sanitize_sql_array([ query_sql, sql_params ])
    end

    def sql_params
      params = {
        target_currency: @family.currency,
        family_id: @family.id,
        start_date: (@months - 1).months.ago.to_date.beginning_of_month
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

    def category_ids_for(names)
      @category_ids ||= {}
      @category_ids[names] ||= @family.categories.where(name: names).pluck(:id)
    end

    # Splits each row into one of the three reported series. Income shares the entries
    # table with spending and is separated only by sign, so without this a paycheck
    # would silently cancel out a month of purchases.
    def series_case_sql
      income = category_ids_for(INCOME_CATEGORY_NAMES)
      bills  = category_ids_for(BILLS_CATEGORY_NAMES)
      clauses = []
      clauses << ActiveRecord::Base.sanitize_sql([ "WHEN t.category_id IN (?) THEN 'income'", income ]) if income.any?
      clauses << ActiveRecord::Base.sanitize_sql([ "WHEN t.category_id IN (?) THEN 'bills'", bills ]) if bills.any?
      "CASE #{clauses.join(' ')} ELSE 'spending' END"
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
          #{series_case_sql} as series,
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
          #{pending_providers_sql}
          #{exclude_tax_advantaged_sql}
          #{scope_to_account_ids_sql}
        GROUP BY period, #{series_case_sql}
      SQL
    end
end
