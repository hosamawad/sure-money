require "test_helper"

class Notification::NtfyTest < ActiveSupport::TestCase
  test "posts the message to server/topic with title, priority and tags headers" do
    requests = stub_http("ntfy.example.com", success_response)

    result = Notification::Ntfy.new(topic: "alerts", server_url: "https://ntfy.example.com").publish(
      message: "Your cash balance may run low.",
      title: "Cash flow warning",
      priority: "high",
      tags: "cash_flow_warning"
    )

    assert result
    assert_equal 1, requests.size
    request = requests.first
    assert_instance_of Net::HTTP::Post, request
    assert_equal "/alerts", request.path
    assert_equal "Cash flow warning", request["Title"]
    assert_equal "high", request["Priority"]
    assert_equal "cash_flow_warning", request["Tags"]
    assert_equal "Your cash balance may run low.", request.body
  end

  test "defaults to the public ntfy.sh server when no server url is given" do
    requests = stub_http("ntfy.sh", success_response)

    result = Notification::Ntfy.new(topic: "alerts").publish(message: "hello")

    assert result
    assert_equal "/alerts", requests.first.path
  end

  test "returns false when the server rejects the message" do
    response = error_response
    stub_http("ntfy.example.com", response)

    result = Notification::Ntfy.new(topic: "alerts", server_url: "https://ntfy.example.com").publish(message: "hello")

    assert_not result
  end

  test "returns false instead of raising when the connection fails" do
    http = stub("http")
    http.stubs(:use_ssl=)
    http.stubs(:open_timeout=)
    http.stubs(:read_timeout=)
    http.stubs(:request).raises(Net::OpenTimeout, "connection timed out")
    Net::HTTP.stubs(:new).returns(http)

    result = nil
    assert_nothing_raised do
      result = Notification::Ntfy.new(topic: "alerts").publish(message: "hello")
    end

    assert_not result
  end

  private
    def stub_http(host, response)
      requests = []
      http = stub("http")
      http.stubs(:use_ssl=)
      http.stubs(:open_timeout=)
      http.stubs(:read_timeout=)
      http.stubs(:request).with { |request| requests << request; true }.returns(response)
      Net::HTTP.stubs(:new).with(host, 443).returns(http)
      requests
    end

    def success_response
      Net::HTTPOK.new("1.1", "200", "OK")
    end

    def error_response
      response = Net::HTTPInternalServerError.new("1.1", "500", "Internal Server Error")
      response.stubs(:body).returns("server exploded")
      response
    end
end
