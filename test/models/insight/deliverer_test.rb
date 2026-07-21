require "test_helper"

class Insight::DelivererTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  setup do
    @family = families(:dylan_family)
    @spending = insights(:spending_anomaly_dining)
    @cash_flow = insights(:cash_flow_warning)
  end

  test "deliverable types are valid insight types" do
    assert_empty Insight::Deliverer::DELIVERABLE_TYPES - Insight::TYPES
  end

  test "does nothing when no channel is enabled" do
    assert_no_enqueued_emails do
      deliver([ @spending, @cash_flow ])
    end

    assert_nil @spending.reload.delivered_at
    assert_nil @cash_flow.reload.delivered_at
  end

  test "emails every family user for each deliverable insight and stamps delivered_at" do
    @family.update!(notify_by_email: true)

    # 2 insights x 2 family users
    assert_enqueued_emails 4 do
      deliver([ @spending, @cash_flow ])
    end

    assert @spending.reload.delivered_at.present?
    assert @cash_flow.reload.delivered_at.present?
  end

  test "filters out non-deliverable insight types" do
    @family.update!(notify_by_email: true)
    other = @family.insights.create!(
      insight_type: "idle_cash",
      priority: "low",
      title: "Idle cash in Checking",
      body: "Checking holds $5,000 with no activity in the last 60 days.",
      dedup_key: "idle_cash:test-account:2026-07"
    )

    assert_no_enqueued_emails do
      deliver([ other ])
    end

    assert_nil other.reload.delivered_at
  end

  test "skips insights that were already delivered" do
    @family.update!(notify_by_email: true)
    @spending.update!(delivered_at: 1.day.ago)

    # Only cash_flow_warning goes out, to 2 users
    assert_enqueued_emails 2 do
      deliver([ @spending, @cash_flow ])
    end
  end

  test "pushes one ntfy message per insight with title, priority and tags" do
    @family.update!(notify_by_ntfy: true, ntfy_topic: "fam-alerts", ntfy_server_url: "https://push.example.com")
    requests = stub_ntfy_http("push.example.com")

    deliver([ @spending, @cash_flow ])

    assert_equal 2, requests.size
    assert requests.all? { |request| request.path == "/fam-alerts" }

    spending_request = requests.find { |request| request["Title"] == @spending.title }
    assert_equal "default", spending_request["Priority"]
    assert_equal "spending_anomaly", spending_request["Tags"]
    assert_equal @spending.body, spending_request.body

    cash_flow_request = requests.find { |request| request["Title"] == @cash_flow.title }
    assert_equal "high", cash_flow_request["Priority"]
  end

  test "uses the default ntfy server when the family has a topic but no server url" do
    @family.update!(notify_by_ntfy: true, ntfy_topic: "fam-alerts")
    requests = stub_ntfy_http("ntfy.sh")

    deliver([ @cash_flow ])

    assert_equal 1, requests.size
  end

  test "does not push when ntfy is enabled but no topic is configured" do
    @family.update!(notify_by_ntfy: true, ntfy_topic: nil)
    Net::HTTP.expects(:new).never

    deliver([ @cash_flow ])

    assert_nil @cash_flow.reload.delivered_at
  end

  test "does not deliver a muted insight type but still delivers other types" do
    @family.update!(notify_by_email: true, muted_insight_types: [ "spending_anomaly" ])

    assert_enqueued_emails 2 do
      deliver([ @spending, @cash_flow ])
    end

    assert_nil @spending.reload.delivered_at
    assert @cash_flow.reload.delivered_at.present?
  end

  test "delivers again once a type is unmuted" do
    @family.update!(notify_by_email: true, muted_insight_types: [ "spending_anomaly" ])
    deliver([ @spending ])
    assert_nil @spending.reload.delivered_at

    @family.update!(muted_insight_types: [])
    assert_enqueued_emails 2 do
      deliver([ @spending ])
    end
    assert @spending.reload.delivered_at.present?
  end

  test "suppresses out-of-app delivery during quiet hours but keeps delivered_at nil for the next run" do
    @family.update!(notify_by_email: true, timezone: "UTC", quiet_hours_enabled: true, quiet_hours_start: 22, quiet_hours_end: 7)

    travel_to Time.utc(2026, 1, 1, 23, 0, 0) do
      assert_no_enqueued_emails do
        deliver([ @spending, @cash_flow ])
      end
    end

    assert_nil @spending.reload.delivered_at
    assert_nil @cash_flow.reload.delivered_at
  end

  test "delivers outside the quiet hours window" do
    @family.update!(notify_by_email: true, timezone: "UTC", quiet_hours_enabled: true, quiet_hours_start: 22, quiet_hours_end: 7)

    travel_to Time.utc(2026, 1, 1, 12, 0, 0) do
      assert_enqueued_emails 4 do
        deliver([ @spending, @cash_flow ])
      end
    end

    assert @spending.reload.delivered_at.present?
    assert @cash_flow.reload.delivered_at.present?
  end

  test "ignores quiet hours when disabled even during the configured window" do
    @family.update!(notify_by_email: true, timezone: "UTC", quiet_hours_enabled: false, quiet_hours_start: 22, quiet_hours_end: 7)

    travel_to Time.utc(2026, 1, 1, 23, 0, 0) do
      assert_enqueued_emails 4 do
        deliver([ @spending, @cash_flow ])
      end
    end
  end

  test "stamps delivered_at even when the ntfy push fails" do
    @family.update!(notify_by_ntfy: true, ntfy_topic: "fam-alerts")
    http = stub("http")
    http.stubs(:use_ssl=)
    http.stubs(:open_timeout=)
    http.stubs(:read_timeout=)
    http.stubs(:request).raises(Errno::ECONNREFUSED)
    Net::HTTP.stubs(:new).returns(http)

    deliver([ @cash_flow ])

    assert @cash_flow.reload.delivered_at.present?
  end

  private
    def deliver(insights)
      Insight::Deliverer.new(@family).deliver(insights)
    end

    def stub_ntfy_http(host)
      requests = []
      http = stub("http")
      http.stubs(:use_ssl=)
      http.stubs(:open_timeout=)
      http.stubs(:read_timeout=)
      http.stubs(:request).with { |request| requests << request; true }.returns(Net::HTTPOK.new("1.1", "200", "OK"))
      Net::HTTP.stubs(:new).with(host, 443).returns(http)
      requests
    end
end
