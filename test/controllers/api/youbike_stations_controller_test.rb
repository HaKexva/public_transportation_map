# frozen_string_literal: true

require "test_helper"

class Api::YoubikeStationsControllerTest < ActionDispatch::IntegrationTest
  def station(id, lat, lng, area_code: "00", region_id: "taipei", brand: "youbike", **extra)
    {
      id:, name: "站#{id}", name_en: nil, district: "大安區", address: "x", lat:, lng:, open: true,
      area_code:, region_id:, brand:, system: brand == "moovo" ? "Moovo 雲林縣" : "YouBike 臺北市",
      system_en: brand == "moovo" ? "Moovo Yunlin" : "YouBike Taipei",
      capacity: 20, bikes: 4, docks: brand == "moovo" ? nil : 16,
      bikes_by_type: { yb2: 4, electric: 0 }, updated_at: "2026-11-20 21:11:32",
      dockless: brand == "moovo"
    }.merge(extra)
  end

  def with_feeds(youbike:, moovo: nil)
    moovo ||= Transit::MoovoFeed::Result.new(stations: [], stale: false, fetched_at: nil)
    youbike_original = Transit::YoubikeFeed.method(:call)
    moovo_original = Transit::MoovoFeed.method(:call)
    Transit::YoubikeFeed.define_singleton_method(:call) { |**| youbike }
    Transit::MoovoFeed.define_singleton_method(:call) { |**| moovo }
    yield
  ensure
    Transit::YoubikeFeed.define_singleton_method(:call, youbike_original)
    Transit::MoovoFeed.define_singleton_method(:call, moovo_original)
  end

  test "index returns stations inside the bbox" do
    result = Transit::YoubikeFeed::Result.new(
      stations: [ station("in", 25.03, 121.54), station("out", 22.6, 120.3) ],
      stale: false,
      fetched_at: Time.zone.parse("2026-11-20 21:12:00")
    )

    with_feeds(youbike: result) do
      get api_youbike_stations_url, params: { bbox: "25.0,121.5,25.1,121.6" }
    end

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal [ "in" ], body["stations"].map { |row| row["id"] }
    assert_equal 2, body["total"]
    assert_equal false, body["truncated"]
    refute body.key?("stale")
    assert_equal 4, body["stations"].first["bikes"]
  end

  test "index merges Moovo stations into the same payload" do
    youbike = Transit::YoubikeFeed::Result.new(
      stations: [ station("yb", 25.03, 121.54) ],
      stale: false,
      fetched_at: Time.zone.parse("2026-11-20 21:12:00")
    )
    moovo = Transit::MoovoFeed::Result.new(
      stations: [ station("moovo:YUN100", 23.71, 120.54, area_code: nil, region_id: "yunlin", brand: "moovo") ],
      stale: false,
      fetched_at: Time.zone.parse("2026-11-20 21:13:00")
    )

    with_feeds(youbike:, moovo:) do
      get api_youbike_stations_url, params: { bbox: "20.0,119.0,26.0,122.0" }
    end

    body = JSON.parse(response.body)
    assert_equal %w[yb moovo:YUN100], body["stations"].map { |row| row["id"] }
    moovo_row = body["stations"].find { |row| row["id"] == "moovo:YUN100" }
    assert_equal "moovo", moovo_row["brand"]
    assert moovo_row["dockless"]
  end

  test "index rejects a malformed bbox" do
    get api_youbike_stations_url, params: { bbox: "north,east" }

    assert_response :unprocessable_entity
    assert_equal [], JSON.parse(response.body)["stations"]
  end

  test "index marks stale data" do
    result = Transit::YoubikeFeed::Result.new(stations: [ station("in", 25.03, 121.54) ], stale: true, error: "boom")

    with_feeds(youbike: result) do
      get api_youbike_stations_url, params: { bbox: "25.0,121.5,25.1,121.6" }
    end

    body = JSON.parse(response.body)
    assert body["stale"]
    assert_equal 1, body["stations"].length
  end

  test "index can filter by bike share region" do
    youbike = Transit::YoubikeFeed::Result.new(
      stations: [
        station("tpe", 25.03, 121.54, area_code: "00", region_id: "taipei"),
        station("ptg", 22.67, 120.49, area_code: "14", region_id: "pingtung")
      ],
      stale: false,
      fetched_at: Time.zone.parse("2026-11-20 21:12:00")
    )

    with_feeds(youbike:) do
      get api_youbike_stations_url, params: { bbox: "20.0,119.0,26.0,122.0", regions: "pingtung" }
    end

    body = JSON.parse(response.body)
    assert_equal [ "ptg" ], body["stations"].map { |row| row["id"] }
    assert_equal [ "pingtung" ], body["regions"]
    assert_equal "pingtung", body["stations"].first["region_id"]
  end

  test "index searches stations by name without a bbox" do
    youbike = Transit::YoubikeFeed::Result.new(
      stations: [
        station("tpe", 25.03, 121.54).merge(name: "大安森林公園", district: "大安區"),
        station("ptg", 22.67, 120.49).merge(name: "屏東文化公園", district: "屏東市")
      ],
      stale: false,
      fetched_at: Time.zone.parse("2026-11-20 21:12:00")
    )

    with_feeds(youbike:) do
      get api_youbike_stations_url, params: { q: "大安" }
    end

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal [ "tpe" ], body["stations"].map { |row| row["id"] }
    assert_equal "大安", body["query"]
  end

  test "index searches stations by district" do
    youbike = Transit::YoubikeFeed::Result.new(
      stations: [
        station("tpe", 25.03, 121.54).merge(name: "站A", district: "信義區"),
        station("ptg", 22.67, 120.49).merge(name: "站B", district: "屏東市")
      ],
      stale: false,
      fetched_at: Time.zone.parse("2026-11-20 21:12:00")
    )

    with_feeds(youbike:) do
      get api_youbike_stations_url, params: { q: "信義" }
    end

    body = JSON.parse(response.body)
    assert_equal [ "tpe" ], body["stations"].map { |row| row["id"] }
  end
end
