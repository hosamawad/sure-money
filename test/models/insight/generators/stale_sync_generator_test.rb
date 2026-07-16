require "test_helper"

class Insight::Generators::StaleSyncGeneratorTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers

  setup do
    @family = families(:dylan_family)
    @generator = Insight::Generators::StaleSyncGenerator.new(@family)
    # The fixture PlaidItem is linked to accounts(:connected) via its
    # plaid_account and has a completed sync stamped "now" (fresh).
    @item = plaid_items(:one)
    @item_sync = syncs(:plaid_item)
  end

  test "emits one insight per stale provider connection" do
    last_synced_at = 4.days.ago
    @item_sync.update!(completed_at: last_synced_at)

    insights = @generator.generate

    assert_equal 1, insights.size
    insight = insights.first
    assert_equal "stale_sync", insight.insight_type
    assert_equal "high", insight.priority
    assert_equal "Test Bank hasn't synced in 4 days", insight.title
    assert_equal "stale_sync:#{@item.id}:#{last_synced_at.to_date.iso8601}", insight.dedup_key
    assert_equal @item.id, insight.metadata[:item_id]
    assert_equal "PlaidItem", insight.metadata[:provider_type]
    assert_equal last_synced_at.to_date.iso8601, insight.metadata[:last_synced_on]
    assert_equal 4, insight.facts[:days_stale]
    assert_equal "Test Bank", insight.facts[:name]
  end

  test "uses the latest completed sync, not an older one" do
    @item_sync.update!(completed_at: 10.days.ago)
    @item.syncs.create!(status: "completed", completed_at: 1.hour.ago)

    assert_empty @generator.generate
  end

  test "skips connections synced within the staleness window" do
    assert_empty @generator.generate
  end

  test "skips connections that never completed a sync" do
    @item_sync.destroy!

    assert_empty @generator.generate
  end

  test "skips connections scheduled for deletion" do
    @item_sync.update!(completed_at: 4.days.ago)
    @item.update!(scheduled_for_deletion: true)

    assert_empty @generator.generate
  end

  test "skips connections with no linked accounts" do
    @item_sync.update!(completed_at: 4.days.ago)
    accounts(:connected).update!(plaid_account: nil)

    assert_empty @generator.generate
  end

  test "ignores manual accounts however stale their own syncs are" do
    # accounts(:depository) is manual; age its account-level sync far past the
    # window. Only the provider item's sync recency may produce an insight.
    syncs(:account).update!(completed_at: 30.days.ago)

    assert_empty @generator.generate
  end

  test "metadata and dedup_key stay stable across nightly runs while facts refresh" do
    @item_sync.update!(completed_at: 4.days.ago)
    first = @generator.generate.first

    travel 1.day do
      second = Insight::Generators::StaleSyncGenerator.new(@family).generate.first

      assert_equal first.metadata, second.metadata
      assert_equal first.dedup_key, second.dedup_key
      assert_equal first.facts[:days_stale] + 1, second.facts[:days_stale]
    end
  end
end
