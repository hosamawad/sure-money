require "net/http"
require "uri"

# Minimal publish client for ntfy (https://docs.ntfy.sh/publish/): one POST to
# "#{server_url}/#{topic}" with Title/Priority/Tags headers and the message as
# the body. Deliberately best-effort — a push notification is never worth
# failing the caller over, so every error is logged and swallowed and the
# return value is a plain success boolean.
class Notification::Ntfy
  DEFAULT_SERVER_URL = "https://ntfy.sh"
  OPEN_TIMEOUT = 5
  READ_TIMEOUT = 5

  def initialize(topic:, server_url: nil)
    @topic = topic
    @server_url = server_url.presence || DEFAULT_SERVER_URL
  end

  # Returns true when ntfy accepted the message, false on any failure.
  def publish(message:, title: nil, priority: nil, tags: nil)
    uri = URI.parse("#{server_url.chomp("/")}/#{topic}")

    request = Net::HTTP::Post.new(uri)
    request["Title"] = title if title.present?
    request["Priority"] = priority if priority.present?
    request["Tags"] = Array(tags).join(",") if tags.present?
    request.body = message

    response = build_http(uri).request(request)
    return true if response.is_a?(Net::HTTPSuccess)

    Rails.logger.error("[Notification::Ntfy] Publish to #{uri.host} failed: #{response.code} #{response.body.to_s.truncate(200)}")
    false
  rescue => e
    Rails.logger.error("[Notification::Ntfy] Publish failed: #{e.class}: #{e.message}")
    false
  end

  private
    attr_reader :topic, :server_url

    def build_http(uri)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = OPEN_TIMEOUT
      http.read_timeout = READ_TIMEOUT
      http
    end
end
