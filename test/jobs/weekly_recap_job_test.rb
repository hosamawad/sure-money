require "test_helper"

class WeeklyRecapJobTest < ActiveJob::TestCase
  include ActionMailer::TestHelper

  setup do
    @family = families(:dylan_family)
  end

  test "without args enqueues one job per family" do
    assert_enqueued_jobs Family.count, only: WeeklyRecapJob do
      WeeklyRecapJob.perform_now
    end
  end

  test "does nothing for an unknown family" do
    assert_nothing_raised do
      WeeklyRecapJob.perform_now(family_id: SecureRandom.uuid)
    end
  end

  test "does nothing for a family without accounts" do
    family = families(:empty)
    family.update!(notify_by_email: true)

    assert_no_emails do
      WeeklyRecapJob.perform_now(family_id: family.id)
    end
  end

  test "sends no email when the family has not opted into email notifications" do
    @family.update!(notify_by_email: false)

    assert_no_emails do
      WeeklyRecapJob.perform_now(family_id: @family.id)
    end
  end

  test "emails every family user when notify_by_email is enabled" do
    @family.update!(notify_by_email: true)

    # dylan_family fixture has 2 users (family_admin, family_member); the
    # mailer delivers synchronously (see WeeklyRecapJob), so assert against
    # actual deliveries rather than enqueued mailer jobs.
    assert_emails 2 do
      WeeklyRecapJob.perform_now(family_id: @family.id)
    end
  end
end
