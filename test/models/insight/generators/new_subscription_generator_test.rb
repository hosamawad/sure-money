require "test_helper"

class Insight::Generators::NewSubscriptionGeneratorTest < ActiveSupport::TestCase
  def setup
    @family = families(:dylan_family)
    @account = accounts(:depository)
    @family.recurring_transactions.destroy_all
  end

  test "is registered and produces a valid, deliverable insight type" do
    assert_includes Insight::GeneratorRegistry::GENERATORS, Insight::Generators::NewSubscriptionGenerator
    assert_equal [ "new_subscription" ], Insight::Generators::NewSubscriptionGenerator.produced_types
    assert_includes Insight::TYPES, "new_subscription"
    assert_includes Insight::Deliverer::DELIVERABLE_TYPES, "new_subscription"
  end

  test "emits an insight for a recently auto-detected recurring series" do
    recurring = build_recurring(merchant: merchants(:netflix), name: nil, amount: 13.99)

    insights = generate
    assert_equal 1, insights.size

    insight = insights.first
    assert_equal "new_subscription", insight.insight_type
    assert_equal "medium", insight.priority
    assert_equal "New subscription detected: Netflix", insight.title

    assert_equal "Netflix", insight.facts[:name]
    assert_equal "$13.99", insight.facts[:amount]
    assert_equal "monthly", insight.facts[:frequency]

    assert_equal recurring.id, insight.metadata[:recurring_transaction_id]
    assert_equal 13.99, insight.metadata[:amount]
    assert_equal "monthly", insight.metadata[:frequency]
    assert_equal "new_subscription:#{recurring.id}", insight.dedup_key
  end

  test "uses high priority for large amounts" do
    build_recurring(name: "Premium Plan", amount: 150)

    insight = generate.first
    assert_equal "high", insight.priority
  end

  test "skips manual recurring transactions" do
    build_recurring(name: "Manually Added", amount: 20, manual: true)

    assert_empty generate
  end

  test "skips series created more than a week ago" do
    recurring = build_recurring(name: "Old Detection", amount: 20)
    recurring.update_column(:created_at, 10.days.ago)

    assert_empty generate
  end

  test "skips inactive series" do
    build_recurring(name: "Cancelled", amount: 20, status: "inactive")

    assert_empty generate
  end

  test "skips transfers" do
    destination = accounts(:credit_card)
    build_recurring(name: "Transfer Bill", amount: 20, destination_account: destination)

    assert_empty generate
  end

  test "skips income (non-positive amount) series" do
    build_recurring(name: "Paycheck", amount: -2000)

    assert_empty generate
  end

  test "skips series with fewer than 2 occurrences recorded" do
    build_recurring(name: "Brand New", amount: 20, occurrence_count: 1)

    assert_empty generate
  end

  test "fires only once for the lifetime of the row" do
    recurring = build_recurring(name: "Streaming Plus", amount: 12)

    first_dedup_key = generate.first.dedup_key
    second_dedup_key = generate.first.dedup_key

    assert_equal first_dedup_key, second_dedup_key
    assert_equal "new_subscription:#{recurring.id}", first_dedup_key
  end

  private
    def generate
      Insight::Generators::NewSubscriptionGenerator.new(@family).generate
    end

    def build_recurring(**attrs)
      @family.recurring_transactions.create!({
        account: @account,
        currency: "USD",
        expected_day_of_month: 5,
        last_occurrence_date: 1.month.ago.to_date,
        next_expected_date: 1.month.from_now.to_date,
        status: "active",
        occurrence_count: 3,
        manual: false
      }.merge(attrs))
    end
end
