require "test_helper"

class WeeklyRecapMailerTest < ActionMailer::TestCase
  test "recap renders subject and body with the recap's figures" do
    user = users(:family_admin)
    family = families(:dylan_family)
    period = Period.custom(start_date: 7.days.ago.to_date, end_date: Date.current)
    recap = WeeklyRecap.new(family, period)

    mail = WeeklyRecapMailer.recap(user: user, recap: recap)

    assert_equal [ user.email ], mail.to
    assert_includes mail.subject, recap.spend_money.format
    assert_includes mail.html_part.decoded, recap.spend_money.format
    assert_includes mail.html_part.decoded, recap.income_money.format
    assert_includes mail.text_part.decoded, recap.spend_money.format

    recap.top_categories.each do |category_spend|
      assert_includes mail.text_part.decoded, category_spend.category.name
    end

    assert_includes mail.html_part.decoded, "http://example.com/"
    assert_includes mail.text_part.decoded, "http://example.com/"
  end

  test "recap surfaces recent high-priority insights" do
    user = users(:family_admin)
    family = families(:dylan_family)
    recap = WeeklyRecap.new(family)

    mail = WeeklyRecapMailer.recap(user: user, recap: recap)

    assert_includes mail.html_part.decoded, insights(:cash_flow_warning).title
  end

  test "recap without upcoming bills renders the empty state" do
    user = users(:family_admin)
    family = families(:empty)
    other_user = User.create!(
      family: family, first_name: "Empty", last_name: "User", email: "empty-recap@example.com",
      password: "password123456", role: "admin", onboarded_at: Time.current
    )
    recap = WeeklyRecap.new(family)

    mail = WeeklyRecapMailer.recap(user: other_user, recap: recap)

    assert_includes mail.html_part.decoded, I18n.t("weekly_recap_mailer.recap.no_upcoming_bills")
  end
end
