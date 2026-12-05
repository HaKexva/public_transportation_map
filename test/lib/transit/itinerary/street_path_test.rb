# frozen_string_literal: true

require "test_helper"

class Transit::Itinerary::StreetPathTest < ActiveSupport::TestCase
  teardown do
    Transit::Itinerary::StreetPath.fetcher = nil
    ENV.delete("OSRM_URL")
    ENV.delete("OSRM_FOOT_URL")
    ENV.delete("OSRM_BIKE_URL")
    ENV.delete("STREET_PATH_ENABLED")
  end

  test "returns nil when disabled" do
    ENV["STREET_PATH_ENABLED"] = "0"
    assert_nil Transit::Itinerary::StreetPath.route(25.033, 121.543, 25.04, 121.55, profile: "foot")
  ensure
    ENV.delete("STREET_PATH_ENABLED")
  end

  test "returns nil for tiny hops" do
    Transit::Itinerary::StreetPath.fetcher = ->(*) { flunk "should not fetch" }
    assert_nil Transit::Itinerary::StreetPath.route(25.033, 121.543, 25.03301, 121.54301, profile: "foot")
  end

  test "returns lat/lon geometry from the fetcher" do
    Transit::Itinerary::StreetPath.fetcher = ->(_profile, *_coords) {
      {
        "geometry" => [ [ 25.033, 121.543 ], [ 25.034, 121.544 ], [ 25.035, 121.545 ] ],
        "meters" => 420.5
      }
    }

    path = Transit::Itinerary::StreetPath.route(25.133, 121.643, 25.135, 121.645, profile: "foot")
    assert_equal 420.5, path["meters"]
    assert_equal [ [ 25.033, 121.543 ], [ 25.034, 121.544 ], [ 25.035, 121.545 ] ], path["geometry"]
  end

  test "walk asks for the foot profile and bike for the bike profile" do
    profiles = []
    Transit::Itinerary::StreetPath.fetcher = ->(profile, from_lat, from_lon, to_lat, to_lon) {
      profiles << profile
      { "geometry" => [ [ from_lat, from_lon ], [ to_lat, to_lon ] ], "meters" => 100.0 }
    }

    Transit::Itinerary::StreetPath.route(25.133, 121.643, 25.135, 121.645, profile: "walk")
    Transit::Itinerary::StreetPath.route(25.133, 121.643, 25.135, 121.645, profile: "cycling")

    assert_equal %w[foot bike], profiles
  end

  test "foot and bike default to sidewalk/cycleway OSRM instances, not the driving demo" do
    assert_equal "https://routing.openstreetmap.de/routed-foot", Transit::Itinerary::StreetPath.base_url("foot")
    assert_equal "https://routing.openstreetmap.de/routed-bike", Transit::Itinerary::StreetPath.base_url("bike")
    refute_equal "https://router.project-osrm.org", Transit::Itinerary::StreetPath.base_url("foot")
    refute_equal "https://router.project-osrm.org", Transit::Itinerary::StreetPath.base_url("bike")
  end

  test "a shared OSRM_URL wins for both profiles and per-profile URLs override the defaults" do
    ENV["OSRM_URL"] = "https://your-osrm.example.com/"
    assert_equal "https://your-osrm.example.com", Transit::Itinerary::StreetPath.base_url("foot")
    assert_equal "https://your-osrm.example.com", Transit::Itinerary::StreetPath.base_url("bike")

    ENV.delete("OSRM_URL")
    ENV["OSRM_FOOT_URL"] = "https://foot.example.com/routed-foot/"
    ENV["OSRM_BIKE_URL"] = "https://bike.example.com/routed-bike/"
    assert_equal "https://foot.example.com/routed-foot", Transit::Itinerary::StreetPath.base_url("foot")
    assert_equal "https://bike.example.com/routed-bike", Transit::Itinerary::StreetPath.base_url("bike")
  end

  test "cache key is versioned so stale driving geometry is not reused" do
    key = Transit::Itinerary::StreetPath.cache_key("foot", 25.033, 121.543, 25.04, 121.55)
    assert_includes key, "street_path/osrm/v2"
    assert_includes key, "foot"
  end

  test "parses a walking OSRM route and keeps its street names" do
    payload = osrm_payload(mode: "walking", name: "松智路")

    parsed = Transit::Itinerary::StreetPath.parse_osrm_payload(payload, "foot")

    assert_equal "foot", parsed["profile"]
    assert_equal [ "松智路" ], parsed["street_names"]
    assert_equal 200.0, parsed["meters"]
    assert_equal [ [ 25.033, 121.543 ], [ 25.04, 121.55 ] ], parsed["geometry"]
  end

  test "rejects a driving route for a foot or bike request instead of drawing the car line" do
    payload = osrm_payload(mode: "driving", name: "松智路")

    assert_raises(JSON::ParserError) { Transit::Itinerary::StreetPath.parse_osrm_payload(payload, "foot") }
    assert_raises(JSON::ParserError) { Transit::Itinerary::StreetPath.parse_osrm_payload(payload, "bike") }
  end

  private

  def osrm_payload(mode:, name:)
    {
      "code" => "Ok",
      "routes" => [ {
        "distance" => 200.0,
        "geometry" => { "coordinates" => [ [ 121.543, 25.033 ], [ 121.55, 25.04 ] ] },
        "legs" => [ { "steps" => [ { "mode" => mode, "name" => name } ] } ]
      } ]
    }
  end
end
