class AddNotificationPreferencesToFamilies < ActiveRecord::Migration[8.1]
  def change
    # Per-insight-type opt-out for out-of-app delivery (F-172). Empty array
    # means every currently-deliverable type is on, matching the "default:
    # all on" requirement without needing a backfill.
    add_column :families, :muted_insight_types, :string, array: true, default: [], null: false

    # Quiet hours window for out-of-app delivery only; the in-app feed is
    # unaffected. Hours are in the family's existing `timezone` column.
    # Defaults (10pm-7am, disabled) are sensible if a family turns the
    # toggle on without touching the hour selects first.
    add_column :families, :quiet_hours_enabled, :boolean, default: false, null: false
    add_column :families, :quiet_hours_start, :integer, default: 22, null: false
    add_column :families, :quiet_hours_end, :integer, default: 7, null: false
  end
end
