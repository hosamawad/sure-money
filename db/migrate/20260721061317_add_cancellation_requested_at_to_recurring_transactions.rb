class AddCancellationRequestedAtToRecurringTransactions < ActiveRecord::Migration[8.1]
  def change
    add_column :recurring_transactions, :cancellation_requested_at, :datetime
  end
end
