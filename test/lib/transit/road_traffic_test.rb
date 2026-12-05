# frozen_string_literal: true

require "test_helper"

class Transit::RoadTrafficTest < ActiveSupport::TestCase
  PAYLOADS = {
    "v2/Road/Traffic/Section/Highway" => [
      { "SectionID" => "BB1", "LinkIDs" => [ { "LinkID" => "3001" } ], "SectionName" => "台1線_0K+0~1K+0", "RoadName" => "台1線", "RoadClass" => 3, "RoadDirection" => "N" },
      { "SectionID" => "BB2", "LinkIDs" => [ { "LinkID" => "3002" } ], "SectionName" => "國道1號", "RoadName" => "國道1號", "RoadClass" => 1, "RoadDirection" => "N" }
    ],
    "v2/Road/Traffic/SectionShape/Highway" => [
      { "SectionID" => "3001", "Geometry" => "LINESTRING(121.5 25.0,121.51 25.01)" },
      { "SectionID" => "3002", "Geometry" => "LINESTRING(121.5 25.0,121.52 25.02)" }
    ],
    "v2/Road/Traffic/Section/City/Taipei" => [
      { "SectionID" => "L_1", "SectionName" => "忠孝東路", "RoadName" => "忠孝東路", "RoadClass" => 6, "RoadDirection" => "E" }
    ],
    "v2/Road/Traffic/SectionShape/City/Taipei" => [
      { "SectionID" => "L_1", "Geometry" => "LINESTRING(121.53 25.04,121.54 25.04)" }
    ],
    "v2/Road/Traffic/Live/Highway" => { "LiveTraffics" => [ { "SectionID" => "3001", "LinkIDs" => [ { "LinkID" => "3001" } ], "TravelSpeed" => 22, "CongestionLevel" => "4" } ] },
    "v2/Road/Traffic/Live/City/Taipei" => { "LiveTraffics" => [ { "SectionID" => "L_1", "TravelSpeed" => 50, "CongestionLevel" => "1" } ] }
  }.freeze

  setup do
    Rails.cache.clear
    @directory = Pathname(Dir.mktmpdir("road_traffic"))
    Transit::RoadTraffic.directory = @directory
    Transit::RoadTraffic.fetcher = ->(path) { PAYLOADS.fetch(path) { [] } }
  end

  teardown do
    Transit::RoadTraffic.fetcher = nil
    Transit::RoadTraffic.directory = nil
    FileUtils.rm_rf(@directory)
    Rails.cache.clear
  end

  test "imports every feed into tiles, matching names to shapes by link id" do
    count = Transit::RoadTraffic.import!(only: %w[Highway Taipei])

    assert_equal 3, count
    assert Transit::RoadTraffic.available?
    sections = Transit::RoadTraffic.sections_in([ 24.9, 121.4, 25.1, 121.7 ], 15)
    names = sections.map { |section| section["name"] }
    assert_includes names, "台1線_0K+0~1K+0"
    assert_includes names, "忠孝東路"
    refute_includes names, "國道1號", "國道 has its own layer"
  end

  test "shows only major roads when zoomed out and streets when zoomed in" do
    Transit::RoadTraffic.import!(only: %w[Highway Taipei])
    box = [ 24.9, 121.4, 25.1, 121.7 ]

    far = Transit::RoadTraffic.sections_in(box, 8).map { |section| section["name"] }
    assert_empty far
    mid = Transit::RoadTraffic.sections_in(box, 10).map { |section| section["name"] }
    assert_equal [ "台1線_0K+0~1K+0" ], mid
    city = Transit::RoadTraffic.sections_in(box, 11).map { |section| section["name"] }
    assert_includes city, "忠孝東路", "metro zoom must include city streets"
    near = Transit::RoadTraffic.sections_in(box, 14).map { |section| section["name"] }
    assert_includes near, "忠孝東路"
  end

  test "snapshot merges live levels from each feed" do
    Transit::RoadTraffic.import!(only: %w[Highway Taipei])

    rows = Transit::RoadTraffic.snapshot([ 24.9, 121.4, 25.1, 121.7 ], 11)["sections"]
    highway = rows.find { |row| row["name"].start_with?("台1線") }
    street = rows.find { |row| row["name"] == "忠孝東路" }
    assert_equal 4, highway["level"]
    assert_equal 22, highway["speed"]
    assert_equal 1, street["level"]
  end

  test "parse_live accepts a bare array from a single Live page and CongestionLevelID fallback" do
    levels = Transit::RoadTraffic.parse_live([
      { "SectionID" => "A", "TravelSpeed" => 10, "CongestionLevel" => "0", "CongestionLevelID" => "4" },
      { "SectionID" => "B", "TravelSpeed" => 40, "CongestionLevel" => "2" }
    ])

    assert_equal({ "level" => 4, "speed" => 10 }, levels["A"])
    assert_equal({ "level" => 2, "speed" => 40 }, levels["B"])
  end

  test "live fetch uses one large page instead of paging the whole feed" do
    calls = []
    Transit::RoadTraffic.fetcher = ->(path) {
      calls << path
      PAYLOADS.fetch(path)
    }

    Transit::RoadTraffic.import!(only: %w[Taipei])
    rows = Transit::RoadTraffic.snapshot([ 24.9, 121.4, 25.1, 121.7 ], 15)["sections"]

    assert_equal 1, calls.count { |path| path.include?("/Live/") }
    assert_equal 1, rows.find { |row| row["name"] == "忠孝東路" }["level"]
  end

  test "a feed that is down leaves its roads without a level instead of failing" do
    Transit::RoadTraffic.import!(only: %w[Highway Taipei])
    Transit::RoadTraffic.fetcher = ->(_path) { raise Timeout::Error, "down" }

    rows = Transit::RoadTraffic.snapshot([ 24.9, 121.4, 25.1, 121.7 ], 15)["sections"]

    assert rows.any?
    assert rows.all? { |row| row["level"].nil? }
  end
end
