require "test_helper"

class CancellationPlaybookTest < ActiveSupport::TestCase
  test "returns a playbook for an exact merchant name" do
    playbook = CancellationPlaybook.for("Netflix")

    assert_not_nil playbook
    assert_equal "https://www.netflix.com/cancelplan", playbook.cancel_url
    assert playbook.steps.present?
  end

  test "normalizes case and surrounding whitespace" do
    assert_not_nil CancellationPlaybook.for("  NETFLIX  ")
    assert_not_nil CancellationPlaybook.for("netflix")
  end

  test "normalizes internal whitespace and punctuation variants" do
    assert_not_nil CancellationPlaybook.for("Amazon   Prime")
    assert_not_nil CancellationPlaybook.for("Amazon, Prime.")
  end

  test "treats a plus sign as the word plus" do
    assert_not_nil CancellationPlaybook.for("Disney+")
    assert_not_nil CancellationPlaybook.for("ESPN+")
    assert_not_nil CancellationPlaybook.for("Paramount+")
  end

  test "drops common corporate suffixes" do
    assert_not_nil CancellationPlaybook.for("Dropbox Inc")
    assert_not_nil CancellationPlaybook.for("Adobe, Inc.")
  end

  test "returns nil for an unknown merchant" do
    assert_nil CancellationPlaybook.for("Some Random Local Shop")
  end

  test "returns nil for a blank name" do
    assert_nil CancellationPlaybook.for(nil)
    assert_nil CancellationPlaybook.for("")
    assert_nil CancellationPlaybook.for("   ")
  end

  test "playbook entry exposes steps as an array" do
    playbook = CancellationPlaybook.for("Spotify")

    assert_kind_of Array, playbook.steps
    assert playbook.steps.all? { |step| step.is_a?(String) }
  end
end
