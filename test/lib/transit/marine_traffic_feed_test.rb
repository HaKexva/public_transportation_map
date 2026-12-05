# frozen_string_literal: true

require "test_helper"

class Transit::MarineTrafficFeedTest < ActiveSupport::TestCase
  setup do
    Rails.cache.clear
    @prev_enabled = ENV["MARINETRAFFIC_ENABLED"]
    @prev_key = ENV["MARINETRAFFIC_API_KEY"]
    ENV["MARINETRAFFIC_ENABLED"] = "true"
    ENV.delete("MARINETRAFFIC_API_KEY")
  end

  teardown do
    if @prev_enabled.nil?
      ENV.delete("MARINETRAFFIC_ENABLED")
    else
      ENV["MARINETRAFFIC_ENABLED"] = @prev_enabled
    end
    if @prev_key.nil?
      ENV.delete("MARINETRAFFIC_API_KEY")
    else
      ENV["MARINETRAFFIC_API_KEY"] = @prev_key
    end
    Rails.cache.clear
  end

  test "normalizes MOT AIS geojson-like rows" do
    rows = [
      {
        "LAT" => 22.619663,
        "LON" => 120.269875,
        "SHIPNAME" => "CHI FU NO1",
        "MMSI" => "416005445",
        "SHIPTYPE" => 60,
        "SPEED" => 0.0,
        "COURSE" => 180.0
      },
      {
        "LAT" => 10.0,
        "LON" => 10.0,
        "SHIPNAME" => "OUT OF BOUNDS",
        "MMSI" => "999",
        "SHIPTYPE" => 60
      }
    ]

    result = Transit::MarineTrafficFeed.new(
      fetcher: -> { { provider: "mot_ais", rows: rows } }
    ).call

    assert_equal "mot_ais", result.provider
    assert_equal 1, result.vessels.size
    ship = result.vessels.first
    assert_equal "CHI FU NO1", ship[:name]
    assert_equal "416005445", ship[:mmsi]
    assert_in_delta 22.619663, ship[:lat]
    assert_in_delta 120.269875, ship[:lng]
  end

  test "returns empty when disabled" do
    ENV["MARINETRAFFIC_ENABLED"] = "0"
    result = Transit::MarineTrafficFeed.new(fetcher: -> { raise "should not fetch" }).call
    assert_empty result.vessels
  end
end
