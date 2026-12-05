# frozen_string_literal: true

require "test_helper"

class GeojsonFlightCatalogTest < ActiveSupport::TestCase
  test "writes great-circle flight geojson for routes with no observed track" do
    root = Rails.root.join("tmp/flight_catalog_#{SecureRandom.hex(4)}")
    empty_tracks = Rails.root.join("tmp/flight_tracks_#{SecureRandom.hex(4)}")
    count = Geojson::FlightCatalog.write_all!(root:, tracks_root: empty_tracks)
    assert_operator count, :>=, 1

    path = root.join("mandarin_tsa_mzg.geojson")
    assert path.exist?
    data = JSON.parse(path.read)
    route = data["features"].find { |feature| feature.dig("properties", "feature_type") == "route" }
    airports = data["features"].select { |feature| feature.dig("properties", "feature_type") == "airport" }

    assert_equal "LineString", route.dig("geometry", "type")
    assert_operator route.dig("geometry", "coordinates").length, :>, 10
    assert_equal 2, airports.length
    assert_equal [ "TSA", "MZG" ], airports.map { |feature| feature.dig("properties", "airport_code") }
    assert airports.none? { |feature| feature.dig("properties", "feature_type") == "station" }
    assert_equal "AE TSA–MZG", route.dig("properties", "ref")
    assert_equal "great_circle", route.dig("properties", "track_source")
    assert_equal Geojson::FlightCatalog::ARC_SAMPLES + 1, route.dig("geometry", "coordinates").length
  ensure
    FileUtils.rm_rf(root) if root
    FileUtils.rm_rf(empty_tracks) if empty_tracks
  end

  test "draws the observed track instead of the great circle when one is learned" do
    root = Rails.root.join("tmp/flight_catalog_#{SecureRandom.hex(4)}")
    tracks_root = Rails.root.join("tmp/flight_tracks_#{SecureRandom.hex(4)}")
    # TSA → KNH really bends south around restricted airspace.
    detour = [
      [ 121.5525, 25.0697 ], [ 121.05, 24.8 ], [ 120.6, 24.5 ], [ 120.15, 24.2 ], [ 119.7, 23.95 ],
      [ 119.2, 23.86 ], [ 118.8, 23.95 ], [ 118.55, 24.2 ], [ 118.3593, 24.4279 ]
    ]
    Geojson::FlightTrackLibrary.record!(
      slug: "mandarin_tsa_knh", direction: "forward", key: "t-1", flight: "AE1277",
      points: detour, root: tracks_root
    )

    Geojson::FlightCatalog.write_all!(root:, tracks_root:)
    data = JSON.parse(root.join("mandarin_tsa_knh.geojson").read)
    route = data["features"].find { |feature| feature.dig("properties", "feature_type") == "route" }

    assert_equal "observed", route.dig("properties", "track_source")
    coords = route.dig("geometry", "coordinates")
    assert coords.any? { |lon, lat| (lon - 119.2).abs < 0.01 && (lat - 23.86).abs < 0.01 },
           "expected the southern detour apex to survive simplification"

    other = JSON.parse(root.join("mandarin_tsa_mzg.geojson").read)
    other_route = other["features"].find { |feature| feature.dig("properties", "feature_type") == "route" }
    assert_equal "great_circle", other_route.dig("properties", "track_source")
  ensure
    FileUtils.rm_rf(root) if root
    FileUtils.rm_rf(tracks_root) if tracks_root
  end

  test "exposes line structs for the routes manifest" do
    line = Geojson::FlightCatalog.lines.find { |entry| entry.slug == "mandarin_tsa_mzg" }
    assert_equal "flight", line.output_subdir
    assert_equal "華信 松山－馬公", line.name
    assert_equal "AE TSA–MZG", line.ref
  end

  test "splits routes by operating airline" do
    lines = Geojson::FlightCatalog.lines
    assert_equal "#7c3aed", lines.find { |entry| entry.slug == "mandarin_tsa_mzg" }.color
    assert_equal "mandarin", lines.find { |entry| entry.slug == "mandarin_tsa_mzg" }.airline
    assert_equal "B7 TSA–MZG", lines.find { |entry| entry.slug == "uni_tsa_mzg" }.ref
    assert_equal "uni", lines.find { |entry| entry.slug == "uni_tsa_mzg" }.airline
    assert_equal "DA TTT–KYD", lines.find { |entry| entry.slug == "daan_ttt_kyd" }.ref
    assert_equal "daan", lines.find { |entry| entry.slug == "daan_ttt_kyd" }.airline
  end

  test "published flight tracks start and end on catalog airports" do
    Transit::FlightScheduleCatalog.routes.each do |slug, entry|
      path = Rails.root.join("public/geojson/flight/#{slug}.geojson")
      assert path.exist?, "missing #{slug}.geojson"
      data = JSON.parse(path.read)
      route = data["features"].find { |feature| feature.dig("geometry", "type") == "LineString" }
      coords = route.dig("geometry", "coordinates")
      from = Transit::FlightScheduleCatalog.airport(entry[:from])
      to = Transit::FlightScheduleCatalog.airport(entry[:to])

      assert_operator coords.length, :>=, 2
      assert_in_delta from[:lon], coords.first[0], 0.0001
      assert_in_delta from[:lat], coords.first[1], 0.0001
      assert_in_delta to[:lon], coords.last[0], 0.0001
      assert_in_delta to[:lat], coords.last[1], 0.0001
    end
  end
end
