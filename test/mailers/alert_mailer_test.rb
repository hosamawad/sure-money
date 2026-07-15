require "test_helper"

class AlertMailerTest < ActionMailer::TestCase
  test "insight_alert uses the insight title as subject and renders body with app link" do
    user = users(:family_admin)
    insight = insights(:cash_flow_warning)

    mail = AlertMailer.insight_alert(user: user, insight: insight)

    assert_equal insight.title, mail.subject
    assert_equal [ user.email ], mail.to
    assert_includes mail.html_part.decoded, insight.body
    assert_includes mail.text_part.decoded, insight.body
    assert_includes mail.html_part.decoded, "http://example.com/"
    assert_includes mail.text_part.decoded, "http://example.com/"
  end
end
