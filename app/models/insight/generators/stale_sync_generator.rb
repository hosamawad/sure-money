# Flags provider connections that have quietly stopped syncing, so the family
# knows their linked balances and transactions are drifting out of date.
#
# Staleness is detected per provider item (the connection), not per account:
# when a connection breaks, every account behind it goes stale at once, and one
# insight per item keeps the feed quiet. Account-level Sync rows are also the
# wrong signal — they record local recalculations that fire on unrelated edits,
# while the item's own last successful sync reflects actual provider fetches.
# Manual accounts have no provider item, so they are inherently excluded.
class Insight::Generators::StaleSyncGenerator < Insight::Generator
  produces "stale_sync"

  STALE_AFTER = 2.days

  def generate
    stale_items.map do |item, last_synced_on|
      days_stale = (Date.current - last_synced_on).to_i
      name = display_name(item)

      build_insight(
        insight_type: "stale_sync",
        priority: "high",
        title: I18n.t("insights.titles.stale_sync", name: name, count: days_stale),
        template_key: "stale_sync",
        facts: {
          name: name,
          days_stale: days_stale,
          last_synced_on: I18n.l(last_synced_on)
        },
        # days_stale is deliberately left out: it grows nightly, and metadata
        # drift would resurface insights the user already dismissed.
        metadata: {
          item_id: item.id,
          provider_type: item.class.name,
          last_synced_on: last_synced_on.iso8601
        },
        dedup_key: "stale_sync:#{item.id}:#{last_synced_on.iso8601}"
      )
    end
  end

  private
    # [item, last_synced_on] pairs for every provider connection whose latest
    # successful sync is older than STALE_AFTER. Reuses the provider registry
    # that ProviderConnectionStatus keeps in lockstep with Family's item
    # associations, and resolves last-synced with one grouped query per
    # provider type instead of Syncable#last_synced_at per item (N+1).
    def stale_items
      ProviderConnectionStatus::PROVIDERS.flat_map do |provider|
        items = family.public_send(provider[:association]).order(:created_at).to_a
        items.reject! { |item| item.respond_to?(:scheduled_for_deletion) && item.scheduled_for_deletion }
        next [] if items.empty?

        last_completed = Sync.completed
          .where(syncable_type: provider[:type], syncable_id: items.map(&:id))
          .group(:syncable_id)
          .maximum(:completed_at)

        items.filter_map do |item|
          last_synced_at = last_completed[item.id]
          # No completed sync yet means the connection is still being set up,
          # not that it went stale.
          next unless last_synced_at && last_synced_at < STALE_AFTER.ago
          # A connection with no linked accounts feeds no visible data; going
          # stale changes nothing the user can see.
          next if item.respond_to?(:accounts) && item.accounts.none?

          [ item, last_synced_at.to_date ]
        end
      end
    end

    def display_name(item)
      if item.respond_to?(:institution_display_name)
        item.institution_display_name
      else
        item.name
      end
    end
end
