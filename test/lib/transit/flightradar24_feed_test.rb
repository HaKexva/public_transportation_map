# frozen_string_literal: true

require "test_helper"

class Transit::Flightradar24FeedTest < ActiveSupport::TestCase
  setup do
    Rails.cache.clear
    @prev = ENV["FLIGHTRADAR24_ENABLED"]
    ENV["FLIGHTRADAR24_ENABLED"] = "true"
  end

  teardown do
    if @prev.nil?
      ENV.delete("FLIGHTRADAR24_ENABLED")
    else
      ENV["FLIGHTRADAR24_ENABLED"] = @prev
    end
    Rails.cache.clear
  end

  test "normalizes flight numbers" do
    assert_equal "B7-8635", Transit::Flightradar24Feed.normalize_flight("B78635")
    assert_equal "B7-8635", Transit::Flightradar24Feed.normalize_flight("B7-8635")
    assert_equal "AE-365", Transit::Flightradar24Feed.normalize_flight("AE365")
  end

  test "keeps domestic catalog aircraft and drops others" do
    payload = {
      "full_count" => 2,
      "version" => 1,
      "abc123" => [
        "780ABC", 24.5, 120.8, 210, 18000, 380, "0000", "F-RMQ1",
        "ATR72", "B-16820", Time.now.to_i, "TSA", "MZG", "B78635", 0, 0, "UIA8635"
      ],
      "zzz999" => [
        "ABC999", 25.0, 121.5, 90, 35000, 450, "0000", "F-TPE1",
        "B77W", "N12345", Time.now.to_i, "TPE", "NRT", "CI100", 0, 0, "CAL100"
      ]
    }

    result = Transit::Flightradar24Feed.new(fetcher: -> { payload }).call
    assert_equal 1, result.aircraft.size
    plane = result.aircraft.first
    assert_equal "B7-8635", plane[:flight]
    assert_equal "TSA", plane[:origin]
    assert_equal "MZG", plane[:destination]
    assert_in_delta 24.5, plane[:lat]
    assert_in_delta 120.8, plane[:lng]
    assert_equal 210.0, plane[:azimuth]
  end

  test "returns empty when disabled" do
    ENV["FLIGHTRADAR24_ENABLED"] = "0"
    result = Transit::Flightradar24Feed.new(fetcher: -> { raise "should not fetch" }).call
    assert_empty result.aircraft
  end
end
