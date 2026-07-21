class AddBudgetBucketToCategories < ActiveRecord::Migration[8.1]
  def change
    add_column :categories, :budget_bucket, :string, default: "flex", null: false
  end
end
