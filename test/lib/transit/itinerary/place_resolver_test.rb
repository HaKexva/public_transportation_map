# frozen_string_literal: true

require "test_helper"

class Transit::ItineraryPlaceResolverTest < ActiveSupport::TestCase
  setup do
    @graph = Transit::Itinerary::Graph.new(
      "stops" => [
        { "name" => "臺中", "name_en" => "", "lat" => 24.137, "lon" => 120.687, "kind" => "rail", "key" => "rail:1" },
        { "name" => "台中", "name_en" => "", "lat" => 24.110, "lon" => 120.616, "kind" => "hsr", "key" => "hsr:1" },
        { "name" => "板橋", "name_en" => "", "lat" => 25.014, "lon" => 121.464, "kind" => "metro", "key" => "metro:1" },
        { "name" => "和平", "name_en" => "Heping", "lat" => 24.786576, "lon" => 121.010721, "kind" => "bus", "key" => "bus:1" }
      ],
      "routes" => [],
      "transfers" => []
    )
    @original_reverse = Transit::Itinerary::PlaceResolver.reverse_admin
    @original_place_searcher = Transit::Itinerary::PlaceResolver.place_searcher
    @original_osm_searcher = Transit::Itinerary::PlaceResolver.osm_place_searcher
    @original_maps = Transit::Itinerary::PlaceResolver.maps_configured
  end

  teardown do
    Transit::Itinerary::PlaceResolver.reverse_admin = @original_reverse
    Transit::Itinerary::PlaceResolver.place_searcher = @original_place_searcher
    Transit::Itinerary::PlaceResolver.osm_place_searcher = @original_osm_searcher
    Transit::Itinerary::PlaceResolver.maps_configured = @original_maps
  end

  test "labels TRA and HSR when the city names only differ by 臺/台" do
    Transit::Itinerary::PlaceResolver.reverse_admin = ->(_lat, _lon) { nil }
    places = Transit::Itinerary::PlaceResolver.search("台中", graph: @graph, limit: 4)

    rail = places.find { |place| place["kind"] == "rail" }
    hsr = places.find { |place| place["kind"] == "hsr" }

    assert_equal "臺中", rail["name"]
    assert_equal "臺中（台鐵）", rail["label"]
    assert_equal "台鐵", rail["detail"]
    assert_equal "台中", hsr["name"]
    assert_equal "台中（高鐵）", hsr["label"]
    assert_equal "高鐵", hsr["detail"]
  end

  test "labels metro stops that share a short city name" do
    Transit::Itinerary::PlaceResolver.reverse_admin = ->(_lat, _lon) { nil }
    place = Transit::Itinerary::PlaceResolver.search("板橋", graph: @graph, limit: 1).first

    assert_equal "板橋（捷運）", place["label"]
    assert_equal "捷運", place["detail"]
  end

  test "bus suggestions include mode and city/district location" do
    Transit::Itinerary::PlaceResolver.reverse_admin = ->(_lat, _lon) { "新竹市東區" }

    place = Transit::Itinerary::PlaceResolver.search("和平", graph: @graph, limit: 4)
      .find { |row| row["kind"] == "bus" && row["name"] == "和平" }

    assert_equal "和平", place["name"]
    assert_equal "公車，新竹市東區", place["detail"]
  end

  test "bus suggestions fall back to city label when district is unknown" do
    Transit::Itinerary::PlaceResolver.reverse_admin = ->(_lat, _lon) { nil }

    place = Transit::Itinerary::PlaceResolver.search("和平", graph: @graph, limit: 8)
      .find { |row| row["kind"] == "bus" && row["name"] == "和平" }

    assert_equal "和平", place["name"]
    assert_match(/\A公車/, place["detail"])
    # Real stop index tags 和平 with Hsinchu → 新竹市.
    assert_includes place["detail"], "新竹市"
  end

  test "suggestions include google landmarks like schools and shops" do
    Transit::Itinerary::PlaceResolver.reverse_admin = ->(_lat, _lon) { nil }
    Transit::Itinerary::PlaceResolver.maps_configured = true
    Transit::Itinerary::PlaceResolver.place_searcher = lambda do |_query, limit:|
      [
        {
          "name" => "開平餐飲學校",
          "lat" => 25.032,
          "lon" => 121.543,
          "admin" => "臺北市大安區",
          "kind" => "place",
          "place_id" => "ChIJschool"
        }
      ].first(limit)
    end

    places = Transit::Itinerary::PlaceResolver.search("開平", graph: @graph, limit: 8)
    landmark = places.find { |row| row["kind"] == "place" }

    assert_equal "開平餐飲學校", landmark["name"]
    assert_equal "地標，臺北市大安區", landmark["detail"]
  end

  test "suggestions include osm places besides bus stops when google is not configured" do
    Transit::Itinerary::PlaceResolver.reverse_admin = ->(_lat, _lon) { nil }
    Transit::Itinerary::PlaceResolver.maps_configured = false
    Transit::Itinerary::PlaceResolver.osm_place_searcher = lambda do |_query, limit:|
      [
        {
          "name" => "大安森林公園",
          "lat" => 25.032,
          "lon" => 121.543,
          "admin" => "臺北市大安區",
          "kind" => "place"
        }
      ].first(limit)
    end

    places = Transit::Itinerary::PlaceResolver.search("大安森林", graph: @graph, limit: 8)
    landmark = places.find { |row| row["kind"] == "place" }

    assert_equal "大安森林公園", landmark["name"]
    assert_equal "地標，臺北市大安區", landmark["detail"]
    assert_in_delta 25.032, landmark["lat"], 0.0001
  end

  def stub_landmark(name: "板橋火車站前廣場", lat: 25.0143, lon: 121.4637)
    Transit::Itinerary::PlaceResolver.reverse_admin = ->(_lat, _lon) { nil }
    Transit::Itinerary::PlaceResolver.maps_configured = false
    Transit::Itinerary::PlaceResolver.osm_place_searcher = lambda do |_query, limit:|
      [ { "name" => name, "lat" => lat, "lon" => lon, "admin" => "新北市板橋區", "kind" => "place" } ].first(limit)
    end
  end

  test "landmarks come before bus stops and stations" do
    stub_landmark

    places = Transit::Itinerary::PlaceResolver.search("板橋", graph: @graph, limit: 8)

    assert_equal "place", places.first["kind"]
    assert_equal "板橋火車站前廣場", places.first["name"]
    assert_includes places.map { |place| place["kind"] }, "metro"
    assert_operator places.index { |place| place["kind"] == "place" }, :<, places.index { |place| place["kind"] == "metro" }
  end

  test "local scope skips landmarks and landmarks scope returns only landmarks" do
    stub_landmark
    calls = 0
    searcher = Transit::Itinerary::PlaceResolver.osm_place_searcher
    Transit::Itinerary::PlaceResolver.osm_place_searcher = ->(query, limit:) { calls += 1; searcher.call(query, limit:) }

    local = Transit::Itinerary::PlaceResolver.search("板橋", graph: @graph, scope: :local)
    assert_equal 0, calls
    assert_empty(local.select { |place| place["kind"] == "place" })
    assert_includes local.map { |place| place["kind"] }, "metro"

    landmarks = Transit::Itinerary::PlaceResolver.search("板橋", graph: @graph, scope: "landmarks")
    assert_equal [ "place" ], landmarks.map { |place| place["kind"] }.uniq
  end

  test "unknown scope behaves like the full search" do
    stub_landmark

    places = Transit::Itinerary::PlaceResolver.search("板橋", graph: @graph, scope: "nonsense")

    assert_equal "place", places.first["kind"]
  end

  test "falls back to osm places when google returns nothing" do
    Transit::Itinerary::PlaceResolver.reverse_admin = ->(_lat, _lon) { nil }
    Transit::Itinerary::PlaceResolver.maps_configured = true
    Transit::Itinerary::PlaceResolver.place_searcher = ->(_query, limit:) { [] }
    Transit::Itinerary::PlaceResolver.osm_place_searcher = lambda do |_query, limit:|
      [
        { "name" => "國立臺灣大學", "lat" => 25.017, "lon" => 121.536, "admin" => "臺北市大安區", "kind" => "place" }
      ].first(limit)
    end

    places = Transit::Itinerary::PlaceResolver.search("臺灣大學", graph: @graph, limit: 8)
    landmark = places.find { |row| row["kind"] == "place" }

    assert_equal "國立臺灣大學", landmark["name"]
  end

  test "call resolves a non-stop place for navigation without google" do
    Transit::Itinerary::PlaceResolver.reverse_admin = ->(_lat, _lon) { nil }
    Transit::Itinerary::PlaceResolver.maps_configured = false
    Transit::Itinerary::PlaceResolver.osm_place_searcher = lambda do |_query, limit:|
      [
        { "name" => "測試非站牌地點", "lat" => 25.032, "lon" => 121.543, "admin" => "臺北市大安區", "kind" => "place" }
      ].first(limit)
    end

    place = Transit::Itinerary::PlaceResolver.call({ query: "測試非站牌地點" }, graph: @graph)

    assert_equal "測試非站牌地點", place["name"]
    assert_in_delta 25.032, place["lat"], 0.0001
    assert_in_delta 121.543, place["lon"], 0.0001
  end
end
