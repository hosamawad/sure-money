class AddOnboardingSubscriptionsAndBudgetTimestampsToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :set_onboarding_subscriptions_at, :datetime
    add_column :users, :set_onboarding_budget_at, :datetime
  end
end
