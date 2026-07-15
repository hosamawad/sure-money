require "test_helper"

class Settings::NotificationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    ensure_tailwind_build
    sign_in users(:family_admin)
  end

  test "get show" do
    get settings_notifications_url

    assert_response :success
  end

  test "update saves the family notification settings" do
    patch settings_notifications_url, params: {
      family: {
        notify_by_email: "1",
        notify_by_ntfy: "1",
        ntfy_topic: "fam-alerts",
        ntfy_server_url: "https://push.example.com"
      }
    }

    assert_redirected_to settings_notifications_url
    family = families(:dylan_family).reload
    assert family.notify_by_email
    assert family.notify_by_ntfy
    assert_equal "fam-alerts", family.ntfy_topic
    assert_equal "https://push.example.com", family.ntfy_server_url
  end

  test "update can disable channels" do
    families(:dylan_family).update!(notify_by_email: true, notify_by_ntfy: true, ntfy_topic: "fam-alerts")

    patch settings_notifications_url, params: {
      family: { notify_by_email: "0", notify_by_ntfy: "0" }
    }

    assert_redirected_to settings_notifications_url
    family = families(:dylan_family).reload
    assert_not family.notify_by_email
    assert_not family.notify_by_ntfy
  end

  test "non-admins cannot view or update notification settings" do
    sign_in users(:family_member)

    get settings_notifications_url
    assert_redirected_to accounts_path

    patch settings_notifications_url, params: { family: { notify_by_email: "1" } }
    assert_redirected_to accounts_path
    assert_not families(:dylan_family).reload.notify_by_email
  end
end
