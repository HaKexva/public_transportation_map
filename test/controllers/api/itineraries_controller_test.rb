# frozen_string_literal: true

require "test_helper"

class ApiItinerariesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @graph = Transit::Itinerary::Compiler.build(patterns: [ {
      id: "blue",
      name: "測試捷運",
      mode: "metro",
      stops: [
        { key: "a", name: "規劃起站", lat: 25.05, lon: 121.50, kind: "metro" },
        { key: "b", name: "規劃迄站", lat: 25.08, lon: 121.50, kind: "metro" }
      ],
      services: { "daily" => { trips: [ [ 8 * 60, 8 * 60 + 12 ] ], headways: [] } }
    } ])
    Transit::Itinerary::Graph.override = @graph
  end

  teardown do
    Transit::Itinerary::Graph.clear_override!
    Transit::Itinerary::PlaceResolver.geocoder = nil
    Transit::Itinerary::PlaceResolver.osm_place_searcher = nil
    Transit::Itinerary::PlaceResolver.maps_configured = nil
  end

  test "plans between two named stops" do
    post api_itineraries_url, params: {
      origin: { query: "規劃起站" },
      destination: { query: "規劃迄站" },
      depart_at: "2026-10-26T07:50"
    }, as: :json

    assert_response :success
    body = JSON.parse(response.body)
    ride = body["itineraries"].first["legs"].find { |leg| leg["kind"] == "ride" }
    assert_equal "測試捷運", ride["name"]
    assert ride["geometry"].length >= 2
  end

  test "fast mode answers with the best connection only" do
    post api_itineraries_url, params: {
      origin: { query: "規劃起站" },
      destination: { query: "規劃迄站" },
      depart_at: "2026-10-26T07:50",
      fast: true
    }, as: :json

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal "測試捷運", body["itineraries"].first["legs"].find { |leg| leg["kind"] == "ride" }["name"]
  end

  test "plans a trip through a stop and waits there for the stay time" do
    Transit::Itinerary::Graph.override = Transit::Itinerary::Compiler.build(patterns: [ {
      id: "line", name: "三點測試線", mode: "metro",
      stops: [
        { key: "a", name: "甲站", lat: 25.05, lon: 121.50, kind: "metro" },
        { key: "b", name: "乙站", lat: 25.08, lon: 121.50, kind: "metro" },
        { key: "c", name: "丙站", lat: 25.11, lon: 121.50, kind: "metro" }
      ],
      services: { "daily" => { trips: [ [ 480, 492, 504 ], [ 540, 552, 564 ], [ 600, 612, 624 ] ], headways: [] } }
    } ])

    post api_itineraries_url, params: {
      origin: { query: "甲站" },
      via: [ { query: "乙站", stay_minutes: 30 } ],
      destination: { query: "丙站" },
      depart_at: "2026-10-26T07:50"
    }, as: :json

    assert_response :success
    trip = JSON.parse(response.body)["trip"]
    assert_equal 2, trip["legs"].length
    assert_equal [ "甲站（捷運）", "乙站（捷運）" ], trip["legs"][0].values_at("from", "to").map { |place| place["name"] }
    assert_equal [ "乙站（捷運）", "丙站（捷運）" ], trip["legs"][1].values_at("from", "to").map { |place| place["name"] }
    assert_equal 30, trip["legs"][0]["stay_minutes"]
    assert_nil trip["failed_leg"]

    # arrive at 乙站 08:12, stay 30 min → leave after 08:42, so the 09:12 train from 乙站
    arrive = Time.zone.parse(trip["legs"][0]["arrive_at"])
    leave = Time.zone.parse(trip["legs"][1]["depart_at"])
    assert_equal arrive + 30.minutes, leave
    ride = trip["legs"][1]["itineraries"].first["legs"].find { |leg| leg["kind"] == "ride" }
    assert_equal "09:12", Time.zone.parse(ride["board_at"]).strftime("%H:%M")
    assert_equal trip["legs"][1]["arrive_at"], trip["arrive_at"]
    assert_equal 30, trip["stay_minutes"]
  end

  test "a longer stay moves the next departure" do
    Transit::Itinerary::Graph.override = Transit::Itinerary::Compiler.build(patterns: [ {
      id: "line", name: "三點測試線", mode: "metro",
      stops: [
        { key: "a", name: "甲站", lat: 25.05, lon: 121.50, kind: "metro" },
        { key: "b", name: "乙站", lat: 25.08, lon: 121.50, kind: "metro" },
        { key: "c", name: "丙站", lat: 25.11, lon: 121.50, kind: "metro" }
      ],
      services: { "daily" => { trips: [ [ 480, 492, 504 ], [ 540, 552, 564 ], [ 600, 612, 624 ] ], headways: [] } }
    } ])

    post api_itineraries_url, params: {
      origin: { query: "甲站" },
      via: [ { query: "乙站", stay_minutes: 100 } ],
      destination: { query: "丙站" },
      depart_at: "2026-10-26T07:50"
    }, as: :json

    trip = JSON.parse(response.body)["trip"]
    ride = trip["legs"][1]["itineraries"].first["legs"].find { |leg| leg["kind"] == "ride" }
    assert_equal "10:12", Time.zone.parse(ride["board_at"]).strftime("%H:%M")
  end

  test "an unknown via stop is rejected" do
    post api_itineraries_url, params: {
      origin: { query: "規劃起站" },
      via: [ { query: "不存在的地址zzzz" } ],
      destination: { query: "規劃迄站" },
      depart_at: "2026-10-26T07:50"
    }, as: :json

    assert_response :unprocessable_entity
    assert_equal 0, JSON.parse(response.body)["via_index"]
  end

  test "blank via rows are ignored and plain plans stay plain" do
    post api_itineraries_url, params: {
      origin: { query: "規劃起站" },
      via: [ { query: "", stay_minutes: 10 } ],
      destination: { query: "規劃迄站" },
      depart_at: "2026-10-26T07:50"
    }, as: :json

    assert_response :success
    body = JSON.parse(response.body)
    assert_nil body["trip"]
    assert body["itineraries"].any?
  end

  test "respects the preferred transport modes" do
    params = {
      origin: { query: "規劃起站" },
      destination: { query: "規劃迄站" },
      depart_at: "2026-10-26T07:50"
    }

    post api_itineraries_url, params: params.merge(modes: %w[metro bus]), as: :json
    assert_response :success
    rides = JSON.parse(response.body)["itineraries"].flat_map { |item| item["legs"].select { |leg| leg["kind"] == "ride" } }
    assert rides.any? { |leg| leg["mode"] == "metro" }

    post api_itineraries_url, params: params.merge(modes: %w[bus]), as: :json
    assert_response :success
    rides = JSON.parse(response.body)["itineraries"].flat_map { |item| item["legs"].select { |leg| leg["kind"] == "ride" } }
    assert rides.none? { |leg| leg["mode"] == "metro" }
  end

  test "plans from a school's gate, not its centre" do
    Transit::Itinerary::SchoolGate.fetcher = lambda do |_place|
      [ { "lat" => 25.0500, "lon" => 121.5000, "tags" => { "entrance" => "main" } } ]
    end

    post api_itineraries_url, params: {
      origin: { lat: 25.0500, lon: 121.5030, name: "測試大學" },
      destination: { query: "規劃迄站" },
      depart_at: "2026-10-26T07:50"
    }, as: :json

    assert_response :success
    origin = JSON.parse(response.body).dig("places", "origin")
    assert_equal "測試大學（大門）", origin["name"]
    assert_in_delta 121.5000, origin["lon"], 0.0001
    assert_equal "大門", origin.dig("gate", "label")
  ensure
    Transit::Itinerary::SchoolGate.fetcher = nil
  end

  test "geocodes an address when no stop matches" do
    Transit::Itinerary::PlaceResolver.geocoder = lambda do |query|
      { "lat" => 25.05, "lon" => 121.50, "name" => query }
    end

    post api_itineraries_url, params: {
      origin: { query: "台北市某地址 100 號" },
      destination: { lat: 25.08, lon: 121.50, name: "規劃迄站" },
      depart_at: "2026-10-26T07:50"
    }, as: :json

    assert_response :success
    assert JSON.parse(response.body)["itineraries"].any?
  end

  test "returns an error when a place cannot be resolved" do
    post api_itineraries_url, params: {
      origin: { query: "不存在的地址zzzz" },
      destination: { query: "規劃迄站" },
      depart_at: "2026-10-26T07:50"
    }, as: :json

    assert_response :unprocessable_entity
    assert_equal "place_not_found", JSON.parse(response.body)["error"]
  end

  test "lists non-stop places and plans to one without google maps" do
    Transit::Itinerary::PlaceResolver.maps_configured = false
    Transit::Itinerary::PlaceResolver.osm_place_searcher = lambda do |_query, limit:|
      [
        { "name" => "規劃起站旁的學校", "lat" => 25.05 - (300.0 / 111_320), "lon" => 121.50, "admin" => "臺北市", "kind" => "place" }
      ].first(limit)
    end

    get places_api_itineraries_url, params: { q: "規劃起站旁的學校" }
    assert_response :success
    places = JSON.parse(response.body)["places"]
    assert places.any? { |place| place["kind"] == "place" && place["name"] == "規劃起站旁的學校" }

    post api_itineraries_url, params: {
      origin: { query: "規劃起站旁的學校" },
      destination: { query: "規劃迄站" },
      depart_at: "2026-10-26T07:50"
    }, as: :json

    assert_response :success
    itineraries = JSON.parse(response.body)["itineraries"]
    assert itineraries.any?
    assert itineraries.first["legs"].first["from"]["name"] == "規劃起站旁的學校"
  end

  test "lists matching places" do
    get places_api_itineraries_url, params: { q: "規劃起" }

    assert_response :success
    places = JSON.parse(response.body)["places"]
    assert_equal [ "規劃起站" ], places.map { |place| place["name"] }
    assert_equal [ "規劃起站（捷運）" ], places.map { |place| place["label"] }
    assert_equal [ "捷運" ], places.map { |place| place["detail"] }
  end

  test "places supports local and landmarks scopes" do
    Transit::Itinerary::PlaceResolver.maps_configured = false
    Transit::Itinerary::PlaceResolver.osm_place_searcher = lambda do |_query, limit:|
      [ { "name" => "規劃起站廣場", "lat" => 25.2, "lon" => 121.9, "admin" => "測試市", "kind" => "place" } ].first(limit)
    end

    get places_api_itineraries_url, params: { q: "規劃起站", scope: "local" }
    local = response.parsed_body["places"]
    assert local.any?
    assert_not_includes local.map { |place| place["kind"] }, "place"

    get places_api_itineraries_url, params: { q: "規劃起站", scope: "landmarks" }
    assert_equal [ "place" ], response.parsed_body["places"].map { |place| place["kind"] }.uniq

    get places_api_itineraries_url, params: { q: "規劃起站" }
    assert_equal "place", response.parsed_body["places"].first["kind"]
  end
end
