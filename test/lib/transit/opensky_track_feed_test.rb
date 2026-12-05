# frozen_string_literal: true

require "test_helper"

class Transit::OpenskyTrackFeedTest < ActiveSupport::TestCase
  PAYLOAD = {
    "icao24" => "89914a",
    "callsign" => "MDA377  ",
    "startTime" => 1_796_295_101,
    "endTime" => 1_796_296_989,
    "path" => [
      [ 1_796_295_125, 25.0687, 121.5651, 0, 92, false ],
      [ 1_796_295_101, 25.0696, 121.5516, -304, 93, false ],
      [ 1_796_295_200, nil, 121.4, 900, 95, false ],
      [ 1_796_295_300, 25.01, 121.40, 1500, 200, false ]
    ]
  }.freeze

  setup do
    Rails.cache.clear
    @prev = ENV["OPENSKY_ENABLED"]
    ENV["OPENSKY_ENABLED"] = "true"
  end

  teardown do
    @prev.nil? ? ENV.delete("OPENSKY_ENABLED") : ENV["OPENSKY_ENABLED"] = @prev
    Rails.cache.clear
  end

  test "parses the path oldest first and drops fixes without a position" do
    result = Transit::OpenskyTrackFeed.new(fetcher: ->(_hex) { PAYLOAD }).call("89914A")

    assert result.present?
    assert_equal 3, result.points.length
    assert_equal [ 25.0696, 121.5516 ], result.points.first.first(2)
    assert_equal 1_796_295_300, result.points.last.last
    assert_equal 1_796_295_101, result.started_at
  end

  test "caches a track per aircraft" do
    calls = 0
    feed = Transit::OpenskyTrackFeed.new(cache: ActiveSupport::Cache::MemoryStore.new, fetcher: ->(_hex) { calls += 1; PAYLOAD })
    2.times { feed.call("89914a") }

    assert_equal 1, calls
  end

  test "rate limiting backs off every aircraft, not just the one that failed" do
    calls = 0
    feed = Transit::OpenskyTrackFeed.new(
      cache: ActiveSupport::Cache::MemoryStore.new,
      fetcher: ->(_hex) { calls += 1; raise Transit::OpenskyTrackFeed::RateLimited, "OpenSky rate limited" }
    )

    first = feed.call("89914a")
    second = feed.call("89913a")

    assert_not first.present?
    assert_equal "OpenSky rate limited", second.error
    assert_equal 1, calls
  end

  test "fails soft on errors and bad input" do
    broken = Transit::OpenskyTrackFeed.new(fetcher: ->(_hex) { raise "boom" })
    assert_not broken.call("89914a").present?

    never = Transit::OpenskyTrackFeed.new(fetcher: ->(_hex) { raise "should not fetch" })
    assert_equal "invalid icao24", never.call("not-hex").error
  end

  test "returns empty when disabled" do
    ENV["OPENSKY_ENABLED"] = "0"
    result = Transit::OpenskyTrackFeed.new(fetcher: ->(_hex) { raise "should not fetch" }).call("89914a")

    assert_equal "disabled", result.error
  end
end
