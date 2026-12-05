# frozen_string_literal: true

require "test_helper"

class GeojsonBusShortReturnsTest < ActiveSupport::TestCase
  test "531 short return clips inbound at 新明成功路口" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "taipei_531.geojson")
      tip = [ 121.590623, 25.06008 ]
      beyond = [ 121.580000, 25.07000 ]
      File.write(path, JSON.generate(
        "id" => "taipei_531", "type" => "FeatureCollection", "name" => "531",
        "properties" => {
          "id" => "taipei_531", "name" => "531", "name_en" => "531", "ref" => "531", "city_id" => "Taipei"
        },
        "features" => [
          { "type" => "Feature",
            "properties" => { "feature_type" => "route", "direction" => 0, "name" => "531" },
            "geometry" => { "type" => "LineString", "coordinates" => [ [ 121.62, 25.08 ], [ 121.55, 25.06 ] ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "route", "direction" => 1, "name" => "531" },
            "geometry" => { "type" => "LineString", "coordinates" => [ [ 121.55, 25.06 ], tip, beyond ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "松山車站", "direction" => 1 },
            "geometry" => { "type" => "Point", "coordinates" => [ 121.55, 25.06 ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "新明成功路口", "direction" => 1 },
            "geometry" => { "type" => "Point", "coordinates" => tip } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "紫雲里", "direction" => 1 },
            "geometry" => { "type" => "Point", "coordinates" => beyond } }
        ]
      ))

      assert Geojson::BusShortReturns.split!(path, Geojson::BusShortReturns::ENTRIES["taipei_531"])
      short_path = Dir[File.join(dir, "taipei_531_*.geojson")].first
      assert short_path
      short = JSON.parse(File.read(short_path))
      assert_equal "返程至新明成功路口", short.dig("properties", "via")
      assert_equal 2, short.dig("properties", "daily_trips")
      inbound = short["features"].find { |f| f.dig("geometry", "type") == "LineString" && f.dig("properties", "direction") == 1 }
      assert_equal tip, inbound.dig("geometry", "coordinates").last
      stops = short["features"].select { |f| f.dig("geometry", "type") == "Point" && f.dig("properties", "direction") == 1 }
        .map { |f| f.dig("properties", "name") }
      assert_equal [ "松山車站", "新明成功路口" ], stops
    end
  end

  test "小10區 holiday afternoon short clips both directions at 貓空纜車站" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "taipei_s10sh.geojson")
      cable = [ 121.588052, 24.968307 ]
      cable_in = [ 121.5881, 24.9685 ]
      sky = [ 121.59534, 24.96784 ]
      sky_in = [ 121.59539, 24.96796 ]
      wanfang = [ 121.570457, 25.001753 ]
      File.write(path, JSON.generate(
        "id" => "taipei_s10sh", "type" => "FeatureCollection", "name" => "小10區",
        "properties" => {
          "id" => "taipei_s10sh", "name" => "小10區", "name_en" => "S10Shuttle",
          "ref" => "小10區", "city_id" => "Taipei",
          "destination" => "貓空站(小天空步道)", "destination_en" => "Maokong Sta. (Mini Skywalk)"
        },
        "features" => [
          { "type" => "Feature",
            "properties" => { "feature_type" => "route", "direction" => 0, "name" => "小10區" },
            "geometry" => { "type" => "LineString", "coordinates" => [ wanfang, cable, sky ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "route", "direction" => 1, "name" => "小10區" },
            "geometry" => { "type" => "LineString", "coordinates" => [ sky_in, cable_in, wanfang ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "萬芳社區", "direction" => 0, "line" => "小10區" },
            "geometry" => { "type" => "Point", "coordinates" => wanfang } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "貓空纜車站", "direction" => 0, "line" => "小10區" },
            "geometry" => { "type" => "Point", "coordinates" => cable } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "貓空站(小天空步道)", "direction" => 0, "line" => "小10區" },
            "geometry" => { "type" => "Point", "coordinates" => sky } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "貓空站(小天空步道)", "direction" => 1, "line" => "小10區" },
            "geometry" => { "type" => "Point", "coordinates" => sky_in } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "貓空纜車站", "direction" => 1, "line" => "小10區" },
            "geometry" => { "type" => "Point", "coordinates" => cable_in } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "萬芳社區", "direction" => 1, "line" => "小10區" },
            "geometry" => { "type" => "Point", "coordinates" => wanfang } }
        ]
      ))

      entry = Geojson::BusShortReturns::ENTRIES["taipei_s10sh"]
      assert Geojson::BusShortReturns.split!(path, entry)

      main = JSON.parse(File.read(path))
      assert_equal "平日及假日12:00前", main.dig("properties", "via")
      assert_equal "貓空站(小天空步道)", main.dig("properties", "destination")

      short_path = Dir[File.join(dir, "taipei_s10sh_*.geojson")].first
      assert short_path
      short = JSON.parse(File.read(short_path))
      assert_equal "假日12:00後不經小天空步道", short.dig("properties", "via")
      assert_equal "貓空纜車站", short.dig("properties", "destination")

      outbound = short["features"].find { |f| f.dig("geometry", "type") == "LineString" && f.dig("properties", "direction") == 0 }
      inbound = short["features"].find { |f| f.dig("geometry", "type") == "LineString" && f.dig("properties", "direction") == 1 }
      assert_equal cable, outbound.dig("geometry", "coordinates").last
      assert_equal cable_in, inbound.dig("geometry", "coordinates").first

      out_stops = short["features"].select { |f| f.dig("geometry", "type") == "Point" && f.dig("properties", "direction") == 0 }
        .map { |f| f.dig("properties", "name") }
      in_stops = short["features"].select { |f| f.dig("geometry", "type") == "Point" && f.dig("properties", "direction") == 1 }
        .map { |f| f.dig("properties", "name") }
      assert_equal [ "萬芳社區", "貓空纜車站" ], out_stops
      assert_equal [ "貓空纜車站", "萬芳社區" ], in_stops
    end
  end

  test "小12 short clips both directions at 富德公墓" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "taipei_s12.geojson")
      fude = [ 121.580579, 25.011762 ]
      fude_in = [ 121.580305, 25.011915 ]
      zoo = [ 121.575, 24.998 ]
      kunyang = [ 121.593, 25.050 ]
      File.write(path, JSON.generate(
        "id" => "taipei_s12", "type" => "FeatureCollection", "name" => "小12",
        "properties" => {
          "id" => "taipei_s12", "name" => "小12", "name_en" => "S12",
          "ref" => "小12", "city_id" => "Taipei",
          "destination" => "貓纜動物園站"
        },
        "features" => [
          { "type" => "Feature",
            "properties" => { "feature_type" => "route", "direction" => 0, "name" => "小12" },
            "geometry" => { "type" => "LineString", "coordinates" => [ kunyang, fude, zoo ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "route", "direction" => 1, "name" => "小12" },
            "geometry" => { "type" => "LineString", "coordinates" => [ zoo, fude_in, kunyang ] } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "捷運昆陽站", "direction" => 0 },
            "geometry" => { "type" => "Point", "coordinates" => kunyang } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "富德公墓", "direction" => 0 },
            "geometry" => { "type" => "Point", "coordinates" => fude } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "貓纜動物園站", "direction" => 0 },
            "geometry" => { "type" => "Point", "coordinates" => zoo } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "貓纜動物園站", "direction" => 1 },
            "geometry" => { "type" => "Point", "coordinates" => zoo } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "富德公墓", "direction" => 1 },
            "geometry" => { "type" => "Point", "coordinates" => fude_in } },
          { "type" => "Feature",
            "properties" => { "feature_type" => "station", "name" => "捷運昆陽站", "direction" => 1 },
            "geometry" => { "type" => "Point", "coordinates" => kunyang } }
        ]
      ))

      assert Geojson::BusShortReturns.split!(path, Geojson::BusShortReturns::ENTRIES["taipei_s12"])
      main = JSON.parse(File.read(path))
      assert_equal "本線", main.dig("properties", "via")

      short = JSON.parse(File.read(Dir[File.join(dir, "taipei_s12_*.geojson")].first))
      assert_equal "只到富德公墓", short.dig("properties", "via")
      assert_equal "富德公墓", short.dig("properties", "destination")
      assert_equal 3, short.dig("properties", "daily_trips")

      out_stops = short["features"].select { |f| f.dig("geometry", "type") == "Point" && f.dig("properties", "direction") == 0 }
        .map { |f| f.dig("properties", "name") }
      in_stops = short["features"].select { |f| f.dig("geometry", "type") == "Point" && f.dig("properties", "direction") == 1 }
        .map { |f| f.dig("properties", "name") }
      assert_equal [ "捷運昆陽站", "富德公墓" ], out_stops
      assert_equal [ "富德公墓", "捷運昆陽站" ], in_stops
    end
  end
end
