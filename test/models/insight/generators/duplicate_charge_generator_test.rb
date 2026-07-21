require "test_helper"

class Insight::Generators::DuplicateChargeGeneratorTest < ActiveSupport::TestCase
  def setup
    @family = families(:dylan_family)
    @account = accounts(:depository)
    @family.recurring_transactions.destroy_all
  end

  test "is registered and produces a valid, deliverable insight type" do
    assert_includes Insight::GeneratorRegistry::GENERATORS, Insight::Generators::DuplicateChargeGenerator
    assert_equal [ "duplicate_charge" ], Insight::Generators::DuplicateChargeGenerator.produced_types
    assert_includes Insight::TYPES, "duplicate_charge"
    assert_includes Insight::Deliverer::DELIVERABLE_TYPES, "duplicate_charge"
  end

  test "emits an insight for the same merchant charging the same amount twice within a few days" do
    first = create_entry(date: 2.days.ago.to_date, amount: 45.00, name: "Shell Gas", merchant: merchants(:amazon))
    second = create_entry(date: 1.day.ago.to_date, amount: 45.00, name: "Shell Gas", merchant: merchants(:amazon))

    insights = generate
    assert_equal 1, insights.size

    insight = insights.first
    assert_equal "duplicate_charge", insight.insight_type
    assert_equal "medium", insight.priority
    assert_equal "Possible duplicate charge: Amazon ($45.00)", insight.title

    assert_equal "Amazon", insight.facts[:name]
    assert_equal "$45.00", insight.facts[:amount]
    assert_equal 1, insight.facts[:gap_days]

    expected_ids = [ first.id, second.id ].sort
    assert_equal expected_ids, insight.metadata[:entry_ids].sort
    assert_equal 45.00, insight.metadata[:amount]
    assert_equal "duplicate_charge:#{expected_ids.join('-')}", insight.dedup_key
  end

  test "uses high priority for large amounts" do
    create_entry(date: 2.days.ago.to_date, amount: 150.00, name: "Big Ticket")
    create_entry(date: 1.day.ago.to_date, amount: 150.00, name: "Big Ticket")

    insight = generate.first
    assert_equal "high", insight.priority
  end

  test "skips charges further apart than the duplicate window" do
    create_entry(date: 10.days.ago.to_date, amount: 45.00, name: "Shell Gas")
    create_entry(date: 1.day.ago.to_date, amount: 45.00, name: "Shell Gas")

    assert_empty generate
  end

  test "skips a single occurrence" do
    create_entry(date: 1.day.ago.to_date, amount: 45.00, name: "Shell Gas")

    assert_empty generate
  end

  test "skips transfers" do
    destination = accounts(:credit_card)
    transfer_transaction_a = Transaction.create!(kind: "funds_movement")
    transfer_transaction_b = Transaction.create!(kind: "funds_movement")
    @account.entries.create!(date: 2.days.ago.to_date, amount: 200, currency: "USD", name: "Transfer", entryable: transfer_transaction_a)
    @account.entries.create!(date: 1.day.ago.to_date, amount: 200, currency: "USD", name: "Transfer", entryable: transfer_transaction_b)

    assert_empty generate
  end

  test "skips income (non-positive amount) entries" do
    create_entry(date: 2.days.ago.to_date, amount: -500, name: "Paycheck")
    create_entry(date: 1.day.ago.to_date, amount: -500, name: "Paycheck")

    assert_empty generate
  end

  test "skips a charge already explained by an active recurring transaction" do
    @family.recurring_transactions.create!(
      account: @account,
      name: "Gym Plus",
      currency: "USD",
      amount: 45.00,
      expected_day_of_month: 5,
      last_occurrence_date: 1.month.ago.to_date,
      next_expected_date: 1.month.from_now.to_date,
      status: "active",
      occurrence_count: 3
    )

    create_entry(date: 2.days.ago.to_date, amount: 45.00, name: "Gym Plus")
    create_entry(date: 1.day.ago.to_date, amount: 45.00, name: "Gym Plus")

    assert_empty generate
  end

  test "does not skip when the matching recurring transaction is inactive" do
    @family.recurring_transactions.create!(
      account: @account,
      name: "Old Series",
      currency: "USD",
      amount: 45.00,
      expected_day_of_month: 5,
      last_occurrence_date: 1.month.ago.to_date,
      next_expected_date: 1.month.from_now.to_date,
      status: "inactive",
      occurrence_count: 3
    )

    create_entry(date: 2.days.ago.to_date, amount: 45.00, name: "Old Series")
    create_entry(date: 1.day.ago.to_date, amount: 45.00, name: "Old Series")

    assert_equal 1, generate.size
  end

  test "does not re-trigger for the same pair across nightly runs" do
    create_entry(date: 2.days.ago.to_date, amount: 45.00, name: "Shell Gas")
    create_entry(date: 1.day.ago.to_date, amount: 45.00, name: "Shell Gas")

    first_dedup_key = generate.first.dedup_key
    second_dedup_key = generate.first.dedup_key

    assert_equal first_dedup_key, second_dedup_key
  end

  private
    def generate
      Insight::Generators::DuplicateChargeGenerator.new(@family).generate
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
