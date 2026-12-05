# frozen_string_literal: true

require "test_helper"
require "tmpdir"

class Transit::ItineraryGeometryTest < ActiveSupport::TestCase
  setup do
    @dir = Pathname(Dir.mktmpdir("itinerary_geometry"))
  end

  teardown do
    FileUtils.rm_rf(@dir)
  end

  test "clips published route vertices between stops instead of stop chords" do
    path = write_geojson(
      features: [
        line("route", [
          [ 121.0, 25.0 ],
          [ 121.01, 25.0 ],
          [ 121.02, 25.01 ],
          [ 121.03, 25.01 ],
          [ 121.04, 25.0 ]
        ]),
        point("station", 121.01, 25.0),
        point("station", 121.03, 25.01)
      ]
    )

    clipped = Transit::Itinerary::Geometry.clip_geojson(
      path.to_s,
      25.0, 121.01,
      25.01, 121.03
    )

    assert_operator clipped.length, :>=, 3
    assert_in_delta 25.0, clipped.first[0], 0.0002
    assert_in_delta 121.01, clipped.first[1], 0.0002
    assert_in_delta 25.01, clipped.last[0], 0.0002
    assert_in_delta 121.03, clipped.last[1], 0.0002
    # Middle bend must survive — a stop-to-stop redraw would be only 2 points.
    assert clipped.any? { |lat, lon| (lat - 25.01).abs < 0.0002 && (lon - 121.02).abs < 0.0002 }
  end

  test "ignores depot spur geometry when clipping" do
    path = write_geojson(
      features: [
        line("route", [ [ 121.0, 25.0 ], [ 121.05, 25.0 ] ]),
        line("depot_spur", [ [ 121.02, 25.0 ], [ 121.02, 25.02 ], [ 121.025, 25.02 ] ])
      ]
    )

    clipped = Transit::Itinerary::Geometry.clip_geojson(
      path.to_s,
      25.0, 121.01,
      25.0, 121.04
    )

    assert_equal 2, clipped.length
    assert clipped.none? { |lat, _lon| lat > 25.001 }
  end

  test "uses via stops to pick the matching direction line" do
    path = write_geojson(
      features: [
        line("route", [ [ 121.0, 25.0 ], [ 121.02, 25.0 ], [ 121.04, 25.0 ] ], direction: 0),
        line("route", [ [ 121.04, 25.01 ], [ 121.02, 25.01 ], [ 121.0, 25.01 ] ], direction: 1)
      ]
    )

    outbound = Transit::Itinerary::Geometry.clip_geojson(
      path.to_s,
      25.0, 121.0,
      25.0, 121.04,
      via: [ { "lat" => 25.0, "lon" => 121.02 } ]
    )
    inbound = Transit::Itinerary::Geometry.clip_geojson(
      path.to_s,
      25.01, 121.04,
      25.01, 121.0,
      via: [ { "lat" => 25.01, "lon" => 121.02 } ]
    )

    assert outbound.all? { |lat, _lon| lat < 25.005 }
    assert inbound.all? { |lat, _lon| lat > 25.005 }
  end

  def write_geojson(features:)
    path = @dir.join("route.geojson")
    File.write(path, JSON.generate("type" => "FeatureCollection", "features" => features))
    path
  end

  def line(feature_type, coordinates, direction: nil)
    props = { "feature_type" => feature_type }
    props["direction"] = direction unless direction.nil?
    {
      "type" => "Feature",
      "properties" => props,
      "geometry" => { "type" => "LineString", "coordinates" => coordinates }
    }
  end

  def point(feature_type, lon, lat)
    {
      "type" => "Feature",
      "properties" => { "feature_type" => feature_type },
      "geometry" => { "type" => "Point", "coordinates" => [ lon, lat ] }
    }
  end
end
