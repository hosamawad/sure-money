class AddNotificationSettingsToFamiliesAndInsights < ActiveRecord::Migration[8.1]
  def change
    add_column :families, :ntfy_server_url, :string
    add_column :families, :ntfy_topic, :string
    add_column :families, :notify_by_email, :boolean, null: false, default: false
    add_column :families, :notify_by_ntfy, :boolean, null: false, default: false

    # Idempotence guard for Insight::Deliverer: nil means "not yet delivered
    # out-of-app"; upsert_insights resets it to nil on a material change so
    # the refreshed numbers redeliver, but a same-numbers refresh leaves it
    # alone so nothing re-sends on every nightly run.
    add_column :insights, :delivered_at, :datetime
  end
end
