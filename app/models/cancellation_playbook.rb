# Lookup for the community-updatable cancellation guide registry at
# config/cancellation_playbooks.yml (F-206). Pure lookup PORO -- no AR
# backing, no persistence -- so a contributor can add/edit a merchant entry
# with a one-line YAML change and no code or migration.
class CancellationPlaybook
  Entry = Struct.new(:merchant, :cancel_url, :phone, :steps, :notes, keyword_init: true)

  PLAYBOOKS_PATH = Rails.root.join("config", "cancellation_playbooks.yml")

  # Corporate/legal suffixes and trailing "+"/domain noise that show up in
  # merchant names but never in the registry's keys.
  SUFFIXES_TO_STRIP = %w[inc llc corp corporation co ltd llp].freeze

  class << self
    # Returns an Entry for the given merchant/name, or nil if no playbook is
    # registered. Lookup is by normalized key -- see .normalize.
    def for(name)
      return nil if name.blank?

      key = normalize(name)
      return nil if key.blank?

      data = playbooks[key]
      return nil unless data

      Entry.new(
        merchant: name,
        cancel_url: data["cancel_url"],
        phone: data["phone"],
        steps: Array(data["steps"]),
        notes: data["notes"]
      )
    end

    # Downcase, strip, collapse whitespace/punctuation, drop common corporate
    # suffixes. "+" is treated as the word "plus" since several subscription
    # brands (Disney+, ESPN+, Paramount+) use it as part of their name.
    def normalize(name)
      return "" if name.blank?

      key = name.to_s.downcase.strip
      key = key.gsub("+", " plus")
      key = key.gsub(/[^a-z0-9\s]/, " ")
      key = key.split(/\s+/).reject { |word| SUFFIXES_TO_STRIP.include?(word) }.join(" ")
      key.strip
    end

    private

      def playbooks
        @playbooks ||= load_playbooks
      end

      def load_playbooks
        raw = YAML.safe_load_file(PLAYBOOKS_PATH) || {}
        raw.is_a?(Hash) ? raw : {}
      rescue Errno::ENOENT
        {}
      end
  end
end
