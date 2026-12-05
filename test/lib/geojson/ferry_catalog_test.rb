# frozen_string_literal: true

require "test_helper"

class Geojson::FerryCatalogTest < ActiveSupport::TestCase
  test "every ferry line declares OSM way geometry" do
    Geojson::FerryCatalog::LINES.each do |line|
      assert line.way_ids.any?, "#{line.slug} should have OSM way_ids"
      assert Geojson::FerryCatalog::FALLBACK_STATIONS_BY_SLUG[line.slug]&.length.to_i >= 2
    end
  end

  test "published ferry GeoJSON uses water tracks instead of pier chords" do
    Geojson::FerryCatalog::LINES.each do |line|
      path = Rails.root.join("public/geojson/ferry/#{line.slug}.geojson")
      assert path.exist?, "missing #{line.slug}.geojson"

      data = JSON.parse(path.read)
      route = Array(data["features"]).find { |feature| feature.dig("geometry", "type") == "LineString" }
      coords = route&.dig("geometry", "coordinates") || []
      source = data.dig("properties", "source").to_s

      expected = Transit::FerryScheduleCatalog.operator(line.slug)
      assert_equal expected[:operator], data.dig("properties", "operator"), "#{line.slug} should carry its operator"
      assert_equal expected[:operator_en], data.dig("properties", "operator_en"), "#{line.slug} should carry its operator_en"

      assert coords.length >= 10, "#{line.slug} should keep OSM track vertices (got #{coords.length})"
      assert_includes source, "ways #{line.way_ids.first}", "#{line.slug} source should cite OSM ways"
      refute_includes source, "SKYTRAIN", "#{line.slug} must not inherit skytrain attribution"
      refute_match(/Pier-to-pier fallback/, source)
    end
  end
end
