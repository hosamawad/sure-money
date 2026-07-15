require "test_helper"

class RecurringTransactionsMaintenanceJobTest < ActiveJob::TestCase
  setup do
    @family = families(:dylan_family)
  end

  test "fans out one job per family when run without args" do
    assert_enqueued_jobs Family.count, only: RecurringTransactionsMaintenanceJob do
      RecurringTransactionsMaintenanceJob.new.perform
    end

    assert_enqueued_with(job: RecurringTransactionsMaintenanceJob, args: [ { family_id: @family.id } ])
  end

  test "cleans up stale rows and schedules debounced identification for a family" do
    RecurringTransaction.expects(:cleanup_stale_for).with(@family).once
    IdentifyRecurringTransactionsJob.expects(:schedule_for).with(@family).once

    RecurringTransactionsMaintenanceJob.new.perform(family_id: @family.id)
  end

  test "skips families with recurring transactions disabled" do
    @family.update!(recurring_transactions_disabled: true)

    RecurringTransaction.expects(:cleanup_stale_for).never
    IdentifyRecurringTransactionsJob.expects(:schedule_for).never

    RecurringTransactionsMaintenanceJob.new.perform(family_id: @family.id)
  end

  test "skips when family is missing" do
    RecurringTransaction.expects(:cleanup_stale_for).never

    RecurringTransactionsMaintenanceJob.new.perform(family_id: SecureRandom.uuid)
  end
end
