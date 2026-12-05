# frozen_string_literal: true

require "test_helper"

class GeojsonBusViaSplitsTest < ActiveSupport::TestCase
  test "小10 via split inserts 草湳大榕樹 and 貓纜指南宮站 on inbound" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "taipei_s10.geojson")
      File.write(path, JSON.generate(
        "id" => "taipei_s10", "type" => "FeatureCollection", "name" => "小10",
        "properties" => {
          "id" => "taipei_s10", "name" => "小10", "name_en" => "S10",
          "ref" => "小10", "city_id" => "Taipei", "color" => "#DB2777"
        },
        "features" => [
          { "type" => "Feature",
            "properties" => { "feature_type" => "route", "direction" => 1, "name" => "小10" },
            "geometry" => { "type" => "LineString", "coordinates" => [ [ 121.60, 24.97 ], [ 121.58, 24.98 ] ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "草湳", "direction" => 1, "line" => "小10" },
            "geometry" => { "type" => "Point", "coordinates" => [ 121.605562, 24.97046871 ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "岐山", "direction" => 1, "line" => "小10" },
            "geometry" => { "type" => "Point", "coordinates" => [ 121.598729, 24.972478 ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "水鋼琴社區", "direction" => 1, "line" => "小10" },
            "geometry" => { "type" => "Point", "coordinates" => [ 121.58108, 24.98178 ] } }
        ]
      ))

      entry = Geojson::BusViaSplits::ENTRIES["taipei_s10"]
      assert Geojson::BusViaSplits.split!(path, entry)

      main = JSON.parse(File.read(path))
      assert_equal "本線", main.dig("properties", "via")

      sibling_path = Dir[File.join(dir, "taipei_s10_*.geojson")].first
      assert sibling_path
      sibling = JSON.parse(File.read(sibling_path))
      assert_equal "經草湳大榕樹、貓纜指南宮站", sibling.dig("properties", "via")
      assert_equal 3, sibling.dig("properties", "daily_trips")

      stops = sibling["features"]
        .select { |f| f.dig("geometry", "type") == "Point" && f.dig("properties", "direction") == 1 }
        .map { |f| f.dig("properties", "name") }
      assert_equal [ "草湳", "草湳大榕樹", "岐山", "貓纜指南宮站", "水鋼琴社區" ], stops
    end
  end

  test "parse_wkt_line extracts lon lat pairs" do
    line = Geojson::BusViaSplits.parse_wkt_line(
      "LINESTRING (121.57 25.00, 121.56 24.99)"
    )
    assert_equal [ [ 121.57, 25.0 ], [ 121.56, 24.99 ] ], line
  end

  test "小15區 via split drops inbound 菁山二／一／莊 for 繞駛菁山路99巷" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "taipei_s15sh.geojson")
      File.write(path, JSON.generate(
        "id" => "taipei_s15sh", "type" => "FeatureCollection", "name" => "小15區",
        "properties" => {
          "id" => "taipei_s15sh", "name" => "小15區", "name_en" => "S15Shuttle",
          "ref" => "小15區", "city_id" => "Taipei", "color" => "#DB2777",
          "holiday_trips" => 3
        },
        "features" => [
          { "type" => "Feature",
            "properties" => { "feature_type" => "route", "direction" => 1, "name" => "小15區" },
            "geometry" => { "type" => "LineString", "coordinates" => [ [ 121.56, 25.15 ], [ 121.55, 25.14 ] ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "菁山三", "direction" => 1 },
            "geometry" => { "type" => "Point", "coordinates" => [ 121.558, 25.147 ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "菁山二", "direction" => 1 },
            "geometry" => { "type" => "Point", "coordinates" => [ 121.5587, 25.1465 ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "菁山一", "direction" => 1 },
            "geometry" => { "type" => "Point", "coordinates" => [ 121.5575, 25.145 ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "菁山莊", "direction" => 1 },
            "geometry" => { "type" => "Point", "coordinates" => [ 121.5573, 25.144 ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "山豬湖", "direction" => 1 },
            "geometry" => { "type" => "Point", "coordinates" => [ 121.556, 25.142 ] } }
        ]
      ))

      assert Geojson::BusViaSplits.split!(path, Geojson::BusViaSplits::ENTRIES["taipei_s15sh"])
      assert_equal "不繞菁山路99巷", JSON.parse(File.read(path)).dig("properties", "via")

      sibling = JSON.parse(File.read(Dir[File.join(dir, "taipei_s15sh_*.geojson")].first))
      assert_equal "繞駛菁山路99巷", sibling.dig("properties", "via")
      assert_equal 5, sibling.dig("properties", "daily_trips")
      assert_nil sibling.dig("properties", "holiday_trips")
      stops = sibling["features"].select { |f| f.dig("geometry", "type") == "Point" }
        .map { |f| f.dig("properties", "name") }
      assert_equal [ "菁山三", "山豬湖" ], stops
    end
  end

  test "小15 via split inserts 菁山遊憩區 stops both directions" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "taipei_s15.geojson")
      File.write(path, JSON.generate(
        "id" => "taipei_s15", "type" => "FeatureCollection", "name" => "小15",
        "properties" => {
          "id" => "taipei_s15", "name" => "小15", "name_en" => "S15",
          "ref" => "小15", "city_id" => "Taipei", "color" => "#DB2777"
        },
        "features" => [
          { "type" => "Feature",
            "properties" => { "feature_type" => "route", "direction" => 0, "name" => "小15" },
            "geometry" => { "type" => "LineString", "coordinates" => [ [ 121.56, 25.15 ], [ 121.57, 25.16 ] ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "route", "direction" => 1, "name" => "小15" },
            "geometry" => { "type" => "LineString", "coordinates" => [ [ 121.57, 25.16 ], [ 121.56, 25.15 ] ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "絹絲瀑布", "direction" => 0 },
            "geometry" => { "type" => "Point", "coordinates" => [ 121.5618, 25.151 ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "松園", "direction" => 0 },
            "geometry" => { "type" => "Point", "coordinates" => [ 121.565, 25.155 ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "松園", "direction" => 1 },
            "geometry" => { "type" => "Point", "coordinates" => [ 121.565, 25.155 ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "絹絲瀑布", "direction" => 1 },
            "geometry" => { "type" => "Point", "coordinates" => [ 121.5616, 25.151 ] } }
        ]
      ))

      assert Geojson::BusViaSplits.split!(path, Geojson::BusViaSplits::ENTRIES["taipei_s15"])
      assert_equal "本線", JSON.parse(File.read(path)).dig("properties", "via")

      sibling = JSON.parse(File.read(Dir[File.join(dir, "taipei_s15_*.geojson")].first))
      assert_equal "繞駛菁山遊憩區", sibling.dig("properties", "via")
      assert_equal 1, sibling.dig("properties", "daily_trips")
      assert_equal %w[saturday sunday], sibling.dig("properties", "off_days")

      out = sibling["features"].select { |f| f.dig("geometry", "type") == "Point" && f.dig("properties", "direction") == 0 }
        .map { |f| f.dig("properties", "name") }
      inbound = sibling["features"].select { |f| f.dig("geometry", "type") == "Point" && f.dig("properties", "direction") == 1 }
        .map { |f| f.dig("properties", "name") }
      assert_equal [ "絹絲瀑布", "菁山遊憩區一", "菁山遊憩區", "松園" ], out
      assert_equal [ "松園", "菁山遊憩區", "菁山遊憩區一", "絹絲瀑布" ], inbound
    end
  end
end
