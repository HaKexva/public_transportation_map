# frozen_string_literal: true

require "test_helper"

class Transit::ItineraryOsmPlaceSearchTest < ActiveSupport::TestCase
  teardown do
    ENV.delete("OSM_PLACE_SEARCH_ENABLED")
    ENV.delete("PHOTON_URL")
    ENV.delete("NOMINATIM_URL")
  end

  test "parses photon features into geocoder-shaped places" do
    payload = {
      "type" => "FeatureCollection",
      "features" => [ {
        "properties" => {
          "osm_type" => "R", "osm_id" => 6_889_830, "osm_key" => "amenity", "osm_value" => "school",
          "name" => "開平餐飲學校", "city" => "臺北市", "district" => "大安區", "countrycode" => "TW"
        },
        "geometry" => { "type" => "Point", "coordinates" => [ 121.5422198, 25.0287779 ] }
      } ]
    }
    stub_osm(photon: payload) do
      places = Transit::Itinerary::OsmPlaceSearch.search("開平餐飲學校", limit: 5)

      assert_equal 1, places.length
      place = places.first
      assert_equal "開平餐飲學校", place["name"]
      assert_equal "臺北市大安區", place["admin"]
      assert_equal "place", place["kind"]
      assert_equal "osm:R:6889830", place["place_id"]
      assert_in_delta 25.0287779, place["lat"], 0.0001
      assert_in_delta 121.5422198, place["lon"], 0.0001
    end
  end

  test "dedupes the same named place returned as relation and way" do
    payload = {
      "type" => "FeatureCollection",
      "features" => [
        photon_feature(name: "大安森林公園", osm_key: "leisure", osm_value: "park"),
        photon_feature(name: "大安森林公園", osm_key: "leisure", osm_value: "park")
      ]
    }
    stub_osm(photon: payload) do
      places = Transit::Itinerary::OsmPlaceSearch.search("大安森林公園", limit: 5)

      assert_equal 1, places.length
    end
  end

  test "drops photon bus stops so places stay non-stop" do
    payload = {
      "type" => "FeatureCollection",
      "features" => [
        photon_feature(name: "復興南路口", osm_key: "highway", osm_value: "bus_stop"),
        photon_feature(name: "大安森林公園", osm_key: "leisure", osm_value: "park")
      ]
    }
    stub_osm(photon: payload) do
      places = Transit::Itinerary::OsmPlaceSearch.search("大安森林公園", limit: 5)

      assert_equal [ "大安森林公園" ], places.map { |place| place["name"] }
    end
  end

  test "falls back to nominatim when photon has no hit" do
    nominatim = [ {
      "osm_type" => "relation", "osm_id" => 6_889_830,
      "category" => "amenity", "type" => "school",
      "name" => "開平餐飲學校", "lat" => "25.0287779", "lon" => "121.5422198",
      "address" => { "city" => "臺北市", "suburb" => "大安區" }, "country_code" => "tw"
    } ]
    stub_osm(photon: { "type" => "FeatureCollection", "features" => [] }, nominatim:) do
      places = Transit::Itinerary::OsmPlaceSearch.search("開平餐飲學校", limit: 5)

      assert_equal [ "開平餐飲學校" ], places.map { |place| place["name"] }
      assert_equal "臺北市大安區", places.first["admin"]
    end
  end

  test "returns empty for short queries and when disabled" do
    # Both paths return before any HTTP call, so no stub is needed here.
    assert_equal [], Transit::Itinerary::OsmPlaceSearch.search("台", limit: 5)

    ENV["OSM_PLACE_SEARCH_ENABLED"] = "0"
    assert_equal [], Transit::Itinerary::OsmPlaceSearch.search("開平餐飲學校", limit: 5)
  end

  private

  def photon_feature(name:, osm_key:, osm_value:)
    {
      "properties" => {
        "osm_type" => "N", "osm_id" => 1, "osm_key" => osm_key, "osm_value" => osm_value,
        "name" => name, "city" => "臺北市", "district" => "大安區", "countrycode" => "TW"
      },
      "geometry" => { "type" => "Point", "coordinates" => [ 121.54, 25.03 ] }
    }
  end

  def stub_osm(photon: nil, nominatim: nil)
    original = Net::HTTP.method(:start)
    Net::HTTP.define_singleton_method(:start) do |host, *_args, **_kwargs, &_block|
      body = host.to_s.include?("nominatim") ? nominatim : photon
      response = Net::HTTPSuccess.new("1.1", "200", "OK")
      response.define_singleton_method(:body) { JSON.generate(body) }
      response
    end
    yield
  ensure
    Net::HTTP.define_singleton_method(:start, original)
  end
end
