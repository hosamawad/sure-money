require "test_helper"

class Insight::Generators::BillUpcomingGeneratorTest < ActiveSupport::TestCase
  def setup
    @family = families(:dylan_family)
    @account = accounts(:depository)
    # Fixture recurring rows aren't due within the alert window and would
    # otherwise pollute count-based assertions below.
    @family.recurring_transactions.destroy_all
  end

  test "is registered and produces a valid, deliverable insight type" do
    assert_includes Insight::GeneratorRegistry::GENERATORS, Insight::Generators::BillUpcomingGenerator
    assert_equal [ "bill_upcoming" ], Insight::Generators::BillUpcomingGenerator.produced_types
    assert_includes Insight::TYPES, "bill_upcoming"
    assert_includes Insight::Deliverer::DELIVERABLE_TYPES, "bill_upcoming"
  end

  test "emits an insight for a series due within the next 3 days" do
    recurring = build_recurring(
      merchant: merchants(:netflix),
      name: nil,
      amount: 15.49,
      next_expected_date: 3.days.from_now.to_date
    )

    insights = generate
    assert_equal 1, insights.size

    insight = insights.first
    assert_equal "bill_upcoming", insight.insight_type
    assert_equal "Netflix charges $15.49 in 3 days", insight.title
    assert_equal "medium", insight.priority
    assert_equal "bill_upcoming:#{recurring.id}:#{recurring.next_expected_date.iso8601}", insight.dedup_key

    assert_equal "Netflix", insight.facts[:name]
    assert_equal "$15.49", insight.facts[:amount]
    assert_equal 3, insight.facts[:days_until]

    assert_equal recurring.id, insight.metadata[:recurring_transaction_id]
    assert_equal 15.49, insight.metadata[:amount]
    assert_equal recurring.next_expected_date.iso8601, insight.metadata[:expected_on]
    assert_not insight.metadata.key?(:days_until)
  end

  test "emits for a series due today" do
    build_recurring(name: "Due Today", amount: 20, next_expected_date: Date.current)

    insights = generate

    assert_equal 1, insights.size
    assert_equal "Due Today charges $20.00 today", insights.first.title
  end

  test "skips a series due more than 3 days out" do
    build_recurring(name: "Too Soon Not Yet", amount: 20, next_expected_date: 4.days.from_now.to_date)

    assert_empty generate
  end

  test "skips a series whose expected date already passed" do
    build_recurring(name: "Already Passed", amount: 20, next_expected_date: 1.day.ago.to_date)

    assert_empty generate
  end

  test "skips inactive series" do
    build_recurring(name: "Inactive Bill", amount: 20, next_expected_date: 1.day.from_now.to_date, status: "inactive")

    assert_empty generate
  end

  test "skips transfers" do
    destination = accounts(:credit_card)
    build_recurring(
      name: "Transfer Bill",
      amount: 20,
      next_expected_date: 1.day.from_now.to_date,
      destination_account: destination
    )

    assert_empty generate
  end

  test "skips income (non-positive amount) series" do
    build_recurring(name: "Paycheck", amount: -2000, next_expected_date: 1.day.from_now.to_date)

    assert_empty generate
  end

  test "escalates to high priority at or above 100 in family currency" do
    build_recurring(name: "Rent", amount: 100, next_expected_date: 1.day.from_now.to_date)
    build_recurring(name: "Streaming", amount: 99.99, next_expected_date: 1.day.from_now.to_date)

    insights = generate.index_by { |i| i.facts[:name] }

    assert_equal "high", insights.fetch("Rent").priority
    assert_equal "medium", insights.fetch("Streaming").priority
  end

  test "dedup_key is stable and metadata unchanged across two runs of the same data" do
    build_recurring(name: "Gym Plus", amount: 45, next_expected_date: 2.days.from_now.to_date)

    first_run = generate
    second_run = generate

    assert_equal first_run.first.dedup_key, second_run.first.dedup_key
    assert_equal first_run.first.metadata, second_run.first.metadata
  end

  test "caps emitted insights and orders by expected date" do
    12.times do |i|
      build_recurring(name: "Bill #{i}", amount: 10 + i, next_expected_date: (i % 4).days.from_now.to_date)
    end

    insights = generate

    assert_equal 10, insights.size
    assert_equal insights.map { |i| i.metadata[:expected_on] }.sort, insights.map { |i| i.metadata[:expected_on] }
  end

  private
    def generate
      Insight::Generators::BillUpcomingGenerator.new(@family).generate
    end

    def build_recurring(**attrs)
      @family.recurring_transactions.create!({
        account: @account,
        currency: "USD",
        expected_day_of_month: 15,
        last_occurrence_date: 1.month.ago.to_date,
        next_expected_date: 1.month.from_now.to_date,
        status: "active",
        occurrence_count: 3
      }.merge(attrs))
    end
end
