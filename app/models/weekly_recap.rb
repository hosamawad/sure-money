# Computes the figures for a family's weekly recap email: total spend, total
# income, top spending categories, upcoming bills in the next 7 days, and any
# high-priority insights generated in the last 7 days. This is a plain data
# object -- WeeklyRecapMailer/its views render the numbers, they don't
# compute anything themselves.
class WeeklyRecap
  TOP_CATEGORIES_LIMIT = 3
  UPCOMING_BILLS_WINDOW = 7.days
  RECENT_INSIGHTS_WINDOW = 7.days

  CategorySpend = Data.define(:category, :total_money)
  UpcomingBill = Data.define(:name, :date, :amount_money)

  attr_reader :family, :period

  def initialize(family, period = self.class.default_period)
    @family = family
    @period = period
  end

  def self.default_period
    Period.custom(start_date: 7.days.ago.to_date, end_date: Date.current)
  end

  def spend_money
    @spend_money ||= Money.new(expense_totals.total, family.currency)
  end

  def income_money
    @income_money ||= Money.new(income_totals.total, family.currency)
  end

  def net_money
    @net_money ||= income_money - spend_money
  end

  # Top 2-3 categories by spend this period, persisted parent categories only
  # (subcategory spend already rolls up into its parent, and synthetic
  # categories like "Uncategorized" are too noisy to headline).
  def top_categories
    @top_categories ||= expense_totals.category_totals
      .reject { |ct| ct.category.subcategory? || ct.category.synthetic? }
      .select { |ct| ct.total.positive? }
      .sort_by { |ct| -ct.total }
      .first(TOP_CATEGORIES_LIMIT)
      .map { |ct| CategorySpend.new(category: ct.category, total_money: Money.new(ct.total, family.currency)) }
  end

  # Active recurring bills expected to charge within the next 7 days.
  def upcoming_bills
    @upcoming_bills ||= upcoming_recurring_transactions
      .map { |rt| UpcomingBill.new(name: rt.merchant&.name || rt.name, date: rt.next_expected_date, amount_money: Money.new(rt.amount, rt.currency)) }
  end

  def upcoming_bills_count
    upcoming_bills.size
  end

  # Sum of upcoming bill amounts, normalized to the family's currency. Rows in
  # a different currency than the family's are excluded from the total (same
  # single-currency assumption RecurringTransaction.total_monthly_cost makes)
  # but still appear individually in upcoming_bills.
  def upcoming_bills_total_money
    @upcoming_bills_total_money ||= begin
      total = upcoming_recurring_transactions.sum(BigDecimal("0")) do |rt|
        rt.currency == family.currency ? rt.amount : 0
      end
      Money.new(total, family.currency)
    end
  end

  # High-priority insights generated in the last 7 days -- the anomalies and
  # warnings worth surfacing in a weekly digest, as opposed to the calmer
  # observational types.
  def recent_insights
    @recent_insights ||= family.insights
      .visible
      .where(priority: "high")
      .where("generated_at >= ?", RECENT_INSIGHTS_WINDOW.ago)
      .ordered
      .to_a
  end

  def any_recent_insights?
    recent_insights.any?
  end

  private
    def upcoming_recurring_transactions
      @upcoming_recurring_transactions ||= family.recurring_transactions
        .active
        .where("next_expected_date >= ? AND next_expected_date <= ?", Date.current, UPCOMING_BILLS_WINDOW.from_now.to_date)
        .order(:next_expected_date)
        .to_a
    end

    def income_statement
      @income_statement ||= IncomeStatement.new(family)
    end

    def expense_totals
      @expense_totals ||= income_statement.expense_totals(period: period)
    end

    def income_totals
      @income_totals ||= income_statement.income_totals(period: period)
    end
end
