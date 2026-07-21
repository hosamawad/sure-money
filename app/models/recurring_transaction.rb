class RecurringTransaction < ApplicationRecord
  include Monetizable

  belongs_to :family
  belongs_to :account, optional: true
  belongs_to :destination_account, optional: true, class_name: "Account"
  belongs_to :merchant, optional: true

  monetize :amount
  monetize :expected_amount_min, allow_nil: true
  monetize :expected_amount_max, allow_nil: true
  monetize :expected_amount_avg, allow_nil: true

  enum :status, { active: "active", inactive: "inactive" }
  enum :frequency, { weekly: "weekly", monthly: "monthly", quarterly: "quarterly", annually: "annually" }

  # A row is considered stale after ~2 missed cycles for its cadence (with a
  # small grace window for the longer cadences).
  INACTIVITY_WINDOWS = {
    "weekly" => 3.weeks,
    "monthly" => 2.months,
    "quarterly" => 6.months + 2.weeks,
    "annually" => 2.years + 1.month
  }.freeze

  validates :amount, presence: true
  validates :currency, presence: true
  validates :expected_day_of_month, presence: true, numericality: { greater_than: 0, less_than_or_equal_to: 31 }
  validates :status, presence: true, inclusion: { in: statuses.keys }
  validates :frequency, presence: true, inclusion: { in: frequencies.keys }
  validates :occurrence_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validate :merchant_or_name_present
  validate :amount_variance_consistency
  validate :transfer_endpoints_consistent

  def merchant_or_name_present
    if merchant_id.blank? && name.blank?
      errors.add(:base, :merchant_or_name_required)
    end
  end

  def amount_variance_consistency
    return unless manual?

    if expected_amount_min.present? && expected_amount_max.present?
      if expected_amount_min > expected_amount_max
        errors.add(:expected_amount_min, "cannot be greater than expected_amount_max")
      end
    end
  end

  # When this row represents a recurring transfer, both endpoints must be
  # present, belong to the same family, and not be the same account.
  def transfer_endpoints_consistent
    return if destination_account_id.blank?

    if account_id.blank?
      errors.add(:account, "must be present on a recurring transfer")
    elsif account.blank?
      # account_id references a row that was destroyed. Mirror the
      # destination_account.blank? branch so the source side surfaces a
      # normal validation error too.
      errors.add(:account, "must exist")
    elsif destination_account.blank?
      # destination_account_id references a row that was destroyed (or never
      # existed). Surface as a normal validation error instead of letting
      # the FK fire on save.
      errors.add(:destination_account, "must exist")
    elsif account_id == destination_account_id
      errors.add(:destination_account, "cannot be the same as the source account")
    elsif account.family_id != destination_account.family_id
      errors.add(:destination_account, "must belong to the same family as the source account")
    end
  end

  def transfer?
    destination_account_id.present?
  end

  scope :for_family, ->(family) { where(family: family) }
  scope :expected_soon, -> { active.where("next_expected_date <= ?", 1.month.from_now) }
  scope :with_family_currency, ->(family) { where(currency: family.currency) }
  scope :accessible_by, ->(user) {
    accessible_account_ids = Account.accessible_by(user).select(:id)
    # A recurring row is accessible when:
    #   * its account_id is in the user's accessible set or null (legacy rows
    #     with no account scoping survive), AND
    #   * its destination_account_id is also accessible OR null (so a recurring
    #     transfer never leaks into the list of a user without access to BOTH
    #     endpoints).
    where(account_id: accessible_account_ids)
      .or(where(account_id: nil))
      .merge(
        where(destination_account_id: accessible_account_ids)
          .or(where(destination_account_id: nil))
      )
  }

  # Class methods for identification and cleanup
  # Schedules pattern identification with debounce to run after all syncs complete
  def self.identify_patterns_for(family)
    IdentifyRecurringTransactionsJob.schedule_for(family)
    0 # Return immediately, actual count will be determined by the job
  end

  # Synchronous pattern identification (for manual triggers from UI)
  def self.identify_patterns_for!(family)
    Identifier.new(family).identify_recurring_patterns
  end

  def self.cleanup_stale_for(family)
    Cleaner.new(family).cleanup_stale_transactions
  end

  # Sum per-row normalized costs into a single Money.
  #
  # LIMITATION: mixing currencies would require per-row FX conversion, so these
  # totals assume a single-currency relation. Callers should pre-scope with
  # `.with_family_currency(family)`; rows in other currencies are ignored so a
  # stray foreign-currency row can't silently corrupt the total.
  def self.total_monthly_cost(relation)
    sum_normalized_costs(relation, :monthly_estimated_cost)
  end

  def self.total_annualized_cost(relation)
    sum_normalized_costs(relation, :annualized_cost)
  end

  def self.sum_normalized_costs(relation, cost_method)
    rows = relation.to_a
    currency = rows.first&.currency || Money.default_currency.iso_code
    total = rows.sum(BigDecimal("0")) do |row|
      row.currency == currency ? row.public_send(cost_method).amount : 0
    end
    Money.new(total, currency)
  end
  private_class_method :sum_normalized_costs

  # Create a manual recurring transfer from an existing Transfer pair.
  # Mirrors `create_from_transaction` but populates source + destination
  # accounts and skips merchant / variance lookup -- transfers are
  # account-pair-shaped, not merchant-shaped.
  def self.create_from_transfer(transfer)
    outflow_entry = transfer.outflow_transaction&.entry
    inflow_entry  = transfer.inflow_transaction&.entry

    raise ArgumentError, "transfer is missing one of its entries" unless outflow_entry && inflow_entry

    source_account      = outflow_entry.account
    destination_account = inflow_entry.account
    family              = source_account.family

    expected_day = outflow_entry.date.day
    next_expected = calculate_next_expected_date_from_today(expected_day)

    create!(
      family: family,
      account: source_account,
      destination_account: destination_account,
      merchant_id: nil,
      # Transfer#name yields "Payment to ..." for liability destinations
      # and "Transfer to ..." otherwise, matching Transfer::Creator's
      # name_prefix logic so the recurring row reads consistently with
      # the originating Transfer.
      name: transfer.name,
      amount: outflow_entry.amount, # positive (outflow), per Sure sign convention
      currency: outflow_entry.currency,
      expected_day_of_month: expected_day,
      last_occurrence_date: outflow_entry.date,
      next_expected_date: next_expected,
      status: "active",
      occurrence_count: 1,
      manual: true
    )
  end

  # Create a manual recurring transaction from an existing transaction
  # Automatically calculates amount variance from past 6 months of matching transactions
  def self.create_from_transaction(transaction, date_variance: 2)
    entry = transaction.entry
    family = entry.account.family
    expected_day = entry.date.day

    # Find matching transactions from the past 6 months
    matching_amounts = find_matching_transaction_amounts(
      family: family,
      merchant_id: transaction.merchant_id,
      name: transaction.merchant_id.present? ? nil : entry.name,
      currency: entry.currency,
      expected_day: expected_day,
      lookback_months: 6,
      account: entry.account
    )

    # Calculate amount variance from historical data
    expected_min = expected_max = expected_avg = nil
    if matching_amounts.size > 1
      # Multiple transactions found - calculate variance
      expected_min = matching_amounts.min
      expected_max = matching_amounts.max
      expected_avg = matching_amounts.sum / matching_amounts.size
    elsif matching_amounts.size == 1
      # Single transaction - no variance yet
      amount = matching_amounts.first
      expected_min = amount
      expected_max = amount
      expected_avg = amount
    end

    # Calculate next expected date relative to today, not the transaction date
    next_expected = calculate_next_expected_date_from_today(expected_day)

    create!(
      family: family,
      account: entry.account,
      merchant_id: transaction.merchant_id,
      name: transaction.merchant_id.present? ? nil : entry.name,
      amount: entry.amount,
      currency: entry.currency,
      expected_day_of_month: expected_day,
      last_occurrence_date: entry.date,
      next_expected_date: next_expected,
      status: "active",
      occurrence_count: matching_amounts.size,
      manual: true,
      expected_amount_min: expected_min,
      expected_amount_max: expected_max,
      expected_amount_avg: expected_avg
    )
  end

  # Find matching transaction entries for variance calculation
  def self.find_matching_transaction_entries(family:, merchant_id:, name:, currency:, expected_day:, lookback_months: 6, account: nil)
    lookback_date = lookback_months.months.ago.to_date

    entries = (account.present? ? account.entries : family.entries)
      .where(entryable_type: "Transaction")
      .where(currency: currency)
      .where("entries.date >= ?", lookback_date)
      .where("EXTRACT(DAY FROM entries.date) BETWEEN ? AND ?",
             [ expected_day - 2, 1 ].max,
             [ expected_day + 2, 31 ].min)
      .order(date: :desc)

    # Filter by merchant or name
    if merchant_id.present?
      # Join with transactions table to filter by merchant_id in SQL (avoids N+1)
      entries
        .joins("INNER JOIN transactions ON transactions.id = entries.entryable_id")
        .where(transactions: { merchant_id: merchant_id })
        .to_a
    else
      entries.where(name: name).to_a
    end
  end

  # Find matching transaction amounts for variance calculation
  def self.find_matching_transaction_amounts(family:, merchant_id:, name:, currency:, expected_day:, lookback_months: 6, account: nil)
    matching_entries = find_matching_transaction_entries(
      family: family,
      merchant_id: merchant_id,
      name: name,
      currency: currency,
      expected_day: expected_day,
      lookback_months: lookback_months,
      account: account
    )

    matching_entries.map(&:amount)
  end

  # Calculate next expected date from today
  def self.calculate_next_expected_date_from_today(expected_day)
    today = Date.current

    # Try this month first
    begin
      this_month_date = Date.new(today.year, today.month, expected_day)
      return this_month_date if this_month_date > today
    rescue ArgumentError
      # Day doesn't exist in this month (e.g., 31st in February)
    end

    # Otherwise use next month
    calculate_next_expected_date_for(today, expected_day)
  end

  def self.calculate_next_expected_date_for(from_date, expected_day)
    next_month = from_date.next_month
    begin
      Date.new(next_month.year, next_month.month, expected_day)
    rescue ArgumentError
      next_month.end_of_month
    end
  end

  # Find matching transactions for this recurring pattern
  def matching_transactions
    # Recurring transfers can't be matched by single-account name/amount —
    # future occurrences carry arbitrary names — so match the Transfer pair.
    return transfer_matching_transactions if transfer?

    # Amount/cadence-scoped Transaction entries on this account (or family).
    base = account.present? ? account.entries : family.entries
    entries = cadence_window_scope(
      amount_window_scope(base.where(entryable_type: "Transaction").where(currency: currency))
    ).order(date: :desc)

    # Filter by merchant or name
    if merchant_id.present?
      # Match by merchant through the entryable (Transaction)
      entries.select do |entry|
        entry.entryable.is_a?(Transaction) && entry.entryable.merchant_id == merchant_id
      end
    else
      # Match by entry name
      entries.where(name: name)
    end
  end

  # Check if this recurring transaction has amount variance configured
  def has_amount_variance?
    expected_amount_min.present? && expected_amount_max.present?
  end

  # Check if this recurring transaction should be marked inactive
  def should_be_inactive?
    return false if last_occurrence_date.nil?
    last_occurrence_date < inactivity_threshold_date
  end

  # Latest date a matching occurrence must have happened for the row to still
  # count as active. Frequency sets the base window (~2 missed cycles); manual
  # rows keep their historically longer 6-month grace unless the cadence
  # window is longer still (quarterly/annually).
  def inactivity_threshold_date
    window = INACTIVITY_WINDOWS.fetch(frequency, 2.months)
    window = [ window, 6.months ].max if manual?
    window.ago.to_date
  end

  # Mark as inactive
  def mark_inactive!
    update!(status: "inactive")
  end

  # Mark as active
  def mark_active!
    update!(status: "active", cancellation_requested_at: nil)
  end

  # Cancellation Playbooks (F-206): a user's declared intent to cancel this
  # subscription. Reuses the existing active/inactive status (no separate
  # "cancelling" state) plus a timestamp so the detail view can show a
  # "verifying no further charges" state distinct from an ordinary manual
  # deactivation. A new matching occurrence (record_occurrence!) clears the
  # timestamp -- it means a charge came in after all, so cancellation didn't
  # take effect (or hasn't yet).
  def mark_as_cancelled!
    update!(status: "inactive", cancellation_requested_at: Time.current)
  end

  def cancellation_requested?
    cancellation_requested_at.present?
  end

  # Best-effort merchant cancellation guide, looked up by merchant name (or
  # the row's free-text name when there's no linked Merchant). Returns nil
  # when no playbook is registered for this merchant -- callers should show
  # a graceful fallback in that case.
  def cancellation_playbook
    CancellationPlaybook.for(merchant&.name || name)
  end

  # Update based on a new transaction occurrence
  def record_occurrence!(transaction_date, transaction_amount = nil)
    self.last_occurrence_date = transaction_date
    self.next_expected_date = calculate_next_expected_date(transaction_date)

    # Update amount variance for manual recurring transactions BEFORE incrementing count
    if manual? && transaction_amount.present?
      update_amount_variance(transaction_amount)
    end

    self.occurrence_count += 1
    self.status = "active"
    self.cancellation_requested_at = nil
    save!
  end

  # Update amount variance tracking based on a new transaction
  def update_amount_variance(transaction_amount)
    # First sample - initialize everything
    if expected_amount_avg.nil?
      self.expected_amount_min = transaction_amount
      self.expected_amount_max = transaction_amount
      self.expected_amount_avg = transaction_amount
      return
    end

    # Update min/max
    self.expected_amount_min = [ expected_amount_min, transaction_amount ].min if expected_amount_min.present?
    self.expected_amount_max = [ expected_amount_max, transaction_amount ].max if expected_amount_max.present?

    # Calculate new average using incremental formula
    # For n samples with average A_n, adding sample x_{n+1} gives:
    # A_{n+1} = A_n + (x_{n+1} - A_n)/(n+1)
    # occurrence_count includes the initial occurrence, so subtract 1 to get variance samples recorded
    n = occurrence_count - 1  # Number of variance samples recorded so far
    self.expected_amount_avg = expected_amount_avg + ((transaction_amount - expected_amount_avg) / (n + 1))
  end

  # Calculate the next expected date based on the last occurrence,
  # advancing by one cycle of this row's frequency.
  def calculate_next_expected_date(from_date = last_occurrence_date)
    from_date = from_date.to_date
    case frequency
    when "weekly"
      from_date + 7.days
    when "quarterly"
      date_on_expected_day(from_date >> 3)
    when "annually"
      date_on_expected_day(from_date >> 12)
    else
      date_on_expected_day(from_date >> 1)
    end
  end

  # Cap on the number of stepping iterations occurrences_between will take,
  # in either the fast-forward phase or the emission phase. Guards against an
  # unbounded loop if a row's data is malformed (e.g. a frequency that never
  # advances). 60 monthly steps is 5 years -- comfortably more than any
  # legitimate stale next_expected_date -- and 60 weekly steps is ~14 months.
  OCCURRENCES_BETWEEN_ITERATION_CAP = 60

  # Projects this series' expected charge dates within an arbitrary date
  # window, for the bill calendar. Steps forward from next_expected_date
  # using calculate_next_expected_date (the single source of truth for
  # frequency/month-end date math -- see that method), so every cadence and
  # clamping rule it handles is honored here too.
  #
  # Backward-compatible with stale rows: if next_expected_date already
  # precedes range_start (e.g. a row that hasn't had its cursor advanced in a
  # while), fast-forwards cycle-by-cycle until it lands inside the window
  # before emitting anything.
  def occurrences_between(range_start, range_end)
    range_start = range_start.to_date
    range_end = range_end.to_date
    return [] if range_end < range_start
    return [] if next_expected_date.nil?

    current_date = next_expected_date.to_date
    iterations = 0

    while current_date < range_start && iterations < OCCURRENCES_BETWEEN_ITERATION_CAP
      current_date = calculate_next_expected_date(current_date)
      iterations += 1
    end

    occurrences = []
    while current_date <= range_end && iterations < OCCURRENCES_BETWEEN_ITERATION_CAP
      occurrences << current_date
      current_date = calculate_next_expected_date(current_date)
      iterations += 1
    end

    occurrences
  end

  # Display amount for calendar/list summaries: the running average when a
  # manual row tracks variance, otherwise the fixed amount. Public wrapper
  # around the private display_cost_amount so callers outside this class
  # (e.g. RecurringTransaction::Calendar) share the same manual-variance
  # logic as the cost helpers below instead of re-deriving it.
  def calendar_amount
    display_cost_amount
  end

  # Get the projected transaction for display
  def projected_entry
    return nil unless active?
    return nil unless next_expected_date.future?

    # Use average amount for manual recurring with variance, otherwise use fixed amount
    display_amount = if manual? && expected_amount_avg.present?
      expected_amount_avg
    else
      amount
    end

    OpenStruct.new(
      date: next_expected_date,
      amount: display_amount,
      currency: currency,
      frequency: frequency,
      merchant: merchant,
      name: merchant.present? ? merchant.name : name,
      recurring: true,
      projected: true,
      amount_min: expected_amount_min,
      amount_max: expected_amount_max,
      amount_avg: expected_amount_avg,
      has_variance: has_amount_variance?,
      transfer: transfer?,
      source_account: account,
      destination_account: destination_account
    )
  end

  # ----- Cost helpers (dashboard "what does this cost me?" figures) -----

  # Estimated cost per month, normalized across cadences. Returns Money.
  def monthly_estimated_cost
    base = display_cost_amount
    normalized = case frequency
    when "weekly" then base * 52 / 12
    when "quarterly" then base / 3
    when "annually" then base / 12
    else base
    end
    Money.new(normalized, currency)
  end

  # Estimated cost per year, normalized across cadences. Returns Money.
  def annualized_cost
    base = display_cost_amount
    normalized = case frequency
    when "weekly" then base * 52
    when "monthly" then base * 12
    when "quarterly" then base * 4
    else base
    end
    Money.new(normalized, currency)
  end

  # ----- Price helpers (price-hike alerts) -----

  def latest_occurrence_amount
    recent_occurrence_amounts.first
  end

  def previous_occurrence_amount
    recent_occurrence_amounts.second
  end

  # Latest charge exceeds the previous one by more than 5%.
  def price_increased?
    latest = latest_occurrence_amount
    previous = previous_occurrence_amount
    return false if latest.nil? || previous.nil? || previous.zero?

    price_increase_percent > 5
  end

  def price_increase_percent
    latest = latest_occurrence_amount
    previous = previous_occurrence_amount
    return 0 if latest.nil? || previous.nil? || previous.zero?

    # previous.abs keeps the sign meaningful for income rows (negative
    # amounts): a larger charge always yields a positive percentage.
    ((latest - previous) / previous.abs * 100).round(2)
  end

  private
    # Display amount used for cost projections: the running average when a
    # manual row tracks variance, otherwise the fixed amount (mirrors the
    # display logic in projected_entry).
    def display_cost_amount
      manual? && expected_amount_avg.present? ? expected_amount_avg : amount
    end

    # Amounts of the two most recent occurrences, newest first, in a single
    # query. Unlike matching_transactions this intentionally skips the amount
    # window: a price hike falls outside the expected amount, which is exactly
    # what the price helpers exist to detect.
    def recent_occurrence_amounts
      @recent_occurrence_amounts ||= begin
        entries = if transfer?
          transfer_matching_transactions.limit(2)
        else
          base = account.present? ? account.entries : family.entries
          scope = cadence_window_scope(
            base.where(entryable_type: "Transaction").where(currency: currency)
          ).order(date: :desc)

          if merchant_id.present?
            scope
              .joins("INNER JOIN transactions ON transactions.id = entries.entryable_id")
              .where(transactions: { merchant_id: merchant_id })
              .limit(2)
          else
            scope.where(name: name).limit(2)
          end
        end

        entries.map(&:amount)
      end
    end
    # Issue #1590: a recurring transfer's future occurrences rarely share the
    # seed's name (user free-text, importer wording, the auto-matcher's
    # "Transfer to ..."), so name-based matching returns [] and the Cleaner
    # would wrongly inactivate a still-active transfer. Match the Transfer
    # *pair* instead — an outflow on the source account paired with an inflow
    # on the destination account, within the usual amount/cadence window — and
    # return the outflow entries (the occurrence-date carrier, consistent with
    # create_from_transfer).
    def transfer_matching_transactions
      return Entry.none unless account && destination_account

      outflow_entries = cadence_window_scope(
        amount_window_scope(account.entries.where(entryable_type: "Transaction").where(currency: currency))
      ).order(date: :desc)

      paired_outflow_transaction_ids = Transfer
        .where(outflow_transaction_id: outflow_entries.select(:entryable_id))
        .where(inflow_transaction_id:
          destination_account.entries.where(entryable_type: "Transaction").select(:entryable_id))
        .pluck(:outflow_transaction_id)

      outflow_entries.where(entryable_id: paired_outflow_transaction_ids)
    end

    # Transaction entries whose amount fits the pattern: exact, or within the
    # configured variance band for manual recurring rows.
    def amount_window_scope(relation)
      if manual? && has_amount_variance?
        relation.where("entries.amount BETWEEN ? AND ?", expected_amount_min, expected_amount_max)
      else
        relation.where("entries.amount = ?", amount)
      end
    end

    # Entries in this row's cadence window: day-of-week ±1 for weekly rows,
    # day-of-month ±2 for everything else (monthly/quarterly/annual charges
    # land on roughly the same day of the month).
    def cadence_window_scope(relation)
      weekly? ? day_of_week_scope(relation) : day_of_month_scope(relation)
    end

    # Entries whose day-of-month lands within ±2 days of the expected day.
    def day_of_month_scope(relation)
      relation.where("EXTRACT(DAY FROM entries.date) BETWEEN ? AND ?",
                     [ expected_day_of_month - 2, 1 ].max,
                     [ expected_day_of_month + 2, 31 ].min)
    end

    # Entries whose day-of-week lands within ±1 day of the expected weekday
    # (derived from the last occurrence, since weekly cadence has no
    # meaningful day-of-month).
    def day_of_week_scope(relation)
      expected_wday = (last_occurrence_date || next_expected_date).wday
      allowed_wdays = [ (expected_wday - 1) % 7, expected_wday, (expected_wday + 1) % 7 ]
      relation.where("EXTRACT(DOW FROM entries.date) IN (?)", allowed_wdays)
    end

    # Same month-arithmetic rule the monthly path has always used: prefer the
    # expected day, fall back to end-of-month when the day doesn't exist
    # (e.g. the 31st in February).
    def date_on_expected_day(month_date)
      Date.new(month_date.year, month_date.month, expected_day_of_month)
    rescue ArgumentError
      month_date.end_of_month
    end

    def monetizable_currency
      currency
    end
end
