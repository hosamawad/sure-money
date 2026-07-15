require "test_helper"

class Insight::Generators::PriceHikeGeneratorTest < ActiveSupport::TestCase
  def setup
    @family = families(:dylan_family)
    @account = accounts(:depository)
    @family.recurring_transactions.destroy_all
  end

  test "is registered and produces a valid, deliverable insight type" do
    assert_includes Insight::GeneratorRegistry::GENERATORS, Insight::Generators::PriceHikeGenerator
    assert_equal [ "price_hike" ], Insight::Generators::PriceHikeGenerator.produced_types
    assert_includes Insight::TYPES, "price_hike"
    assert_includes Insight::Deliverer::DELIVERABLE_TYPES, "price_hike"
  end

  test "emits an insight when the latest occurrence is more than 5% above the previous one" do
    recurring = build_recurring(merchant: merchants(:netflix), name: nil, amount: 17.99)
    create_entry(date: 2.months.ago.beginning_of_month + 4.days, amount: 15.99, name: "Netflix", merchant: merchants(:netflix))
    create_entry(date: 1.month.ago.beginning_of_month + 4.days, amount: 17.99, name: "Netflix", merchant: merchants(:netflix))

    insights = generate
    assert_equal 1, insights.size

    insight = insights.first
    assert_equal "price_hike", insight.insight_type
    assert_equal "high", insight.priority
    assert_equal "Netflix price increased 13%", insight.title

    assert_equal "Netflix", insight.facts[:name]
    assert_equal "$15.99", insight.facts[:old_amount]
    assert_equal "$17.99", insight.facts[:new_amount]
    assert_equal 13, insight.facts[:percent]

    assert_equal recurring.id, insight.metadata[:recurring_transaction_id]
    assert_equal 17.99, insight.metadata[:latest_amount]
    assert_equal "price_hike:#{recurring.id}:17.99", insight.dedup_key
  end

  test "skips a series whose price is stable" do
    build_recurring(name: "Gym Plus", amount: 100)
    create_entry(date: 2.months.ago.beginning_of_month + 4.days, amount: 100, name: "Gym Plus")
    create_entry(date: 1.month.ago.beginning_of_month + 4.days, amount: 100, name: "Gym Plus")

    assert_empty generate
  end

  test "skips a series whose price decreased" do
    build_recurring(name: "Internet", amount: 40)
    create_entry(date: 2.months.ago.beginning_of_month + 4.days, amount: 60, name: "Internet")
    create_entry(date: 1.month.ago.beginning_of_month + 4.days, amount: 40, name: "Internet")

    assert_empty generate
  end

  test "skips an increase of 5% or less" do
    build_recurring(name: "Cloud Storage", amount: 104)
    create_entry(date: 2.months.ago.beginning_of_month + 4.days, amount: 100, name: "Cloud Storage")
    create_entry(date: 1.month.ago.beginning_of_month + 4.days, amount: 104, name: "Cloud Storage")

    assert_empty generate
  end

  test "skips inactive series" do
    build_recurring(name: "Old Subscription", amount: 20, status: "inactive")
    create_entry(date: 2.months.ago.beginning_of_month + 4.days, amount: 10, name: "Old Subscription")
    create_entry(date: 1.month.ago.beginning_of_month + 4.days, amount: 20, name: "Old Subscription")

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
    create_entry(date: 1.month.ago.beginning_of_month + 4.days, amount: 20, name: "Brand New")

    assert_empty generate
  end

  test "a further hike re-triggers with a new dedup_key" do
    build_recurring(name: "Streaming Plus", amount: 12)
    create_entry(date: 3.months.ago.beginning_of_month + 4.days, amount: 10, name: "Streaming Plus")
    create_entry(date: 2.months.ago.beginning_of_month + 4.days, amount: 12, name: "Streaming Plus")

    first_dedup_key = generate.first.dedup_key
    assert_equal "price_hike:#{@family.recurring_transactions.find_by!(name: "Streaming Plus").id}:12.0", first_dedup_key

    # A second, larger hike lands on top of the same series.
    create_entry(date: 1.month.ago.beginning_of_month + 4.days, amount: 15, name: "Streaming Plus")

    second_dedup_key = generate.first.dedup_key

    assert_not_equal first_dedup_key, second_dedup_key
    assert_equal "price_hike:#{@family.recurring_transactions.find_by!(name: "Streaming Plus").id}:15.0", second_dedup_key
  end

  private
    def generate
      Insight::Generators::PriceHikeGenerator.new(@family).generate
    end

    def build_recurring(**attrs)
      @family.recurring_transactions.create!({
        account: @account,
        currency: "USD",
        expected_day_of_month: 5,
        last_occurrence_date: 1.month.ago.to_date,
        next_expected_date: 1.month.from_now.to_date,
        status: "active",
        occurrence_count: 3
      }.merge(attrs))
    end

    def create_entry(date:, amount:, name:, merchant: nil)
      transaction = Transaction.create!(merchant: merchant, category: categories(:food_and_drink))
      @account.entries.create!(
        date: date,
        amount: amount,
        currency: "USD",
        name: name,
        entryable: transaction
      )
    end
end
