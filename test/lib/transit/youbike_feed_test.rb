# frozen_string_literal: true

require "test_helper"

class YoubikeFeedTest < ActiveSupport::TestCase
  def row(overrides = {})
    {
      "station_no" => "500101001",
      "name_tw" => "捷運科技大樓站",
      "name_en" => "MRT Technology Bldg. Sta.",
      "district_tw" => "大安區",
      "address_tw" => "復興南路二段235號前",
      "status" => 1,
      "parking_spaces" => 28,
      "available_spaces" => 27,
      "empty_spaces" => 0,
      "area_code" => "00",
      "available_spaces_detail" => { "yb2" => 25, "eyb" => 2 },
      "lat" => "25.02605",
      "lng" => "121.5436",
      "updated_at" => "2026-11-20 21:11:32"
    }.merge(overrides)
  end

  test "normalize keeps open stations with counts and drops rows without coordinates" do
    feed = Transit::YoubikeFeed.new(cache: ActiveSupport::Cache::MemoryStore.new, fetcher: -> { [] })
    stations = feed.normalize([
      row,
      row("station_no" => "2", "status" => 2),
      row("station_no" => "3", "lat" => "0", "lng" => "0"),
      row("station_no" => "4", "area_code" => "14", "lat" => "22.67", "lng" => "120.49")
    ])

    assert_equal %w[500101001 2 4], stations.map { |station| station[:id] }
    first = stations.first
    assert first[:open]
    assert_equal 27, first[:bikes]
    assert_equal 0, first[:docks]
    assert_equal 28, first[:capacity]
    assert_equal({ yb2: 25, electric: 2 }, first[:bikes_by_type])
    assert_in_delta 25.02605, first[:lat]
    assert_equal "00", first[:area_code]
    assert_equal "taipei", first[:region_id]
    assert_equal "pingtung", stations.last[:region_id]
    assert_equal "P-Bike", stations.last[:legacy]
    refute stations[1][:open]
  end

  test "call serves cached stations without refetching" do
    cache = ActiveSupport::Cache::MemoryStore.new
    calls = 0
    fetcher = -> { calls += 1; [ row ] }

    first = Transit::YoubikeFeed.new(cache:, fetcher:).call
    second = Transit::YoubikeFeed.new(cache:, fetcher:).call

    assert_equal 1, calls
    assert_equal 1, first.stations.length
    refute second.stale?
  end

  test "call falls back to the last good snapshot when the feed fails" do
    cache = ActiveSupport::Cache::MemoryStore.new
    Transit::YoubikeFeed.new(cache:, fetcher: -> { [ row ] }).call
    cache.delete(Transit::YoubikeFeed::CACHE_KEY)
    cache.delete(Transit::YoubikeFeed::FAILED_KEY)

    result = Transit::YoubikeFeed.new(cache:, fetcher: -> { raise Transit::YoubikeFeed::Error, "boom" }).call

    assert result.stale?
    assert_equal "boom", result.error
    assert_equal 1, result.stations.length
  end

  test "within filters by bbox and reports truncation" do
    stations = [
      { lat: 25.0, lng: 121.5, area_code: "00" },
      { lat: 25.1, lng: 121.6, area_code: "00" },
      { lat: 24.0, lng: 120.0, area_code: "01" }
    ]

    matched, truncated = Transit::YoubikeFeed.within(stations, [ 24.9, 121.4, 25.2, 121.7 ], limit: 1)
    assert_equal 1, matched.length
    assert truncated

    matched, truncated = Transit::YoubikeFeed.within(stations, [ 24.9, 121.4, 25.2, 121.7 ], limit: 10)
    assert_equal 2, matched.length
    refute truncated
  end

  test "within can narrow to area codes" do
    stations = [
      { lat: 25.0, lng: 121.5, area_code: "00" },
      { lat: 22.6, lng: 120.5, area_code: "14" }
    ]

    matched, _truncated = Transit::YoubikeFeed.within(
      stations,
      [ 20.0, 119.0, 26.0, 122.0 ],
      limit: 10,
      area_codes: %w[14]
    )
    assert_equal [ "14" ], matched.map { |station| station[:area_code] }
  end
end
