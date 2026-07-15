class RecurringTransactionsMaintenanceJob < ApplicationJob
  queue_as :scheduled

  # Nightly safety net for families whose syncs/imports (the usual triggers)
  # haven't fired recently: retires stale recurring rows and re-runs pattern
  # identification.
  #
  # Without args (cron): fans out one job per family.
  # With family_id: maintains that family's recurring transactions.
  def perform(family_id: nil)
    if family_id.present?
      maintain_for_family(family_id)
    else
      fan_out
    end
  end

  private
    def fan_out
      Family.find_each do |family|
        RecurringTransactionsMaintenanceJob.perform_later(family_id: family.id)
      rescue => e
        Rails.logger.error("Failed to enqueue recurring transaction maintenance for family #{family.id}: #{e.message}")
      end
    end

    def maintain_for_family(family_id)
      family = Family.find_by(id: family_id)
      return unless family
      return if family.recurring_transactions_disabled?

      RecurringTransaction.cleanup_stale_for(family)
      # Debounced, sync-aware identification (same path the sync/import
      # triggers use) rather than running the Identifier inline here.
      IdentifyRecurringTransactionsJob.schedule_for(family)
    end
end
