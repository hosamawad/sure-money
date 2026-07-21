require "test_helper"

class PwaControllerTest < ActionDispatch::IntegrationTest
  test "manifest responds successfully for html accept headers" do
    get "/manifest", headers: { "Accept" => "text/html" }

    assert_response :success
    assert_equal "application/manifest+json", response.media_type
    assert_includes response.body, '"start_url": "/"'
  end

  test "manifest returns valid JSON with the required web app manifest keys" do
    get "/manifest"

    assert_response :success

    manifest = JSON.parse(response.body)

    assert_equal "Sure", manifest["name"]
    assert_equal "Sure", manifest["short_name"]
    assert_equal "/", manifest["start_url"]
    assert_equal "standalone", manifest["display"]
    assert_equal "/", manifest["scope"]
    assert manifest["theme_color"].present?
    assert manifest["background_color"].present?

    icon_sizes = manifest["icons"].map { |icon| icon["sizes"] }
    assert_includes icon_sizes, "192x192"
    assert_includes icon_sizes, "512x512"
    assert manifest["icons"].any? { |icon| icon["purpose"] == "maskable" }, "expected a maskable icon"
  end

  test "service worker responds successfully with javascript content type" do
    get "/service-worker"

    assert_response :success
    assert_equal "application/javascript", response.media_type
    assert_includes response.body, "self.addEventListener"
  end

  test "offline shell responds successfully and does not require authentication" do
    get pwa_offline_path

    assert_response :success
    assert_includes response.body, "Sure"
  end
end
