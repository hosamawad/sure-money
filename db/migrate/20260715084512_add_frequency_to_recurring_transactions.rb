class AddFrequencyToRecurringTransactions < ActiveRecord::Migration[8.1]
  def change
    # Existing rows were all detected by the monthly-only identifier, so the
    # "monthly" default backfills them correctly.
    add_column :recurring_transactions, :frequency, :string, default: "monthly", null: false
  end
end
