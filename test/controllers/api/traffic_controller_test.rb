# frozen_string_literal: true

require "test_helper"

class ApiTrafficControllerTest < ActionDispatch::IntegrationTest
  setup do
    Rails.cache.clear
    Transit::FreewayTraffic.fetcher = lambda do |name|
      case name
      when "Section"
        "<SectionList><Sections><Section><SectionID>0001</SectionID><SectionName>國道1號(甲到乙)</SectionName><RoadName>國道1號</RoadName><RoadDirection>N</RoadDirection><SpeedLimit>100</SpeedLimit></Section></Sections></SectionList>"
      when "SectionShape"
        "<SectionShapeList><SectionShapes><SectionShape><SectionID>0001</SectionID><Geometry>LINESTRING(121.5 25.0,121.6 25.1)</Geometry></SectionShape></SectionShapes></SectionShapeList>"
      else
        "<LiveTrafficList><UpdateTime>2026-12-03T21:35:00+08:00</UpdateTime><LiveTraffics><LiveTraffic><SectionID>0001</SectionID><TravelTime>12</TravelTime><TravelSpeed>45</TravelSpeed><CongestionLevel>3</CongestionLevel></LiveTraffic></LiveTraffics></LiveTrafficList>"
      end
    end
  end

  teardown do
    Transit::FreewayTraffic.fetcher = nil
    Rails.cache.clear
  end

  test "serves the section shapes" do
    get api_traffic_shapes_url

    assert_response :success
    section = JSON.parse(response.body)["sections"].first
    assert_equal "0001", section["id"]
    assert_equal [ [ 25.0, 121.5 ], [ 25.1, 121.6 ] ], section["coords"]
    assert_match(/max-age=3600/, response.headers["Cache-Control"])
  end

  test "serves live speeds keyed by section" do
    get api_traffic_live_url

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal 45, body.dig("sections", "0001", "speed")
    assert_equal 3, body.dig("sections", "0001", "level")
    assert_equal "freeway", body["scope"]
  end

  test "stays up with an empty answer when the feed is down" do
    Transit::FreewayTraffic.fetcher = ->(_name) { raise Timeout::Error, "down" }

    get api_traffic_live_url

    assert_response :success
    assert_equal({}, JSON.parse(response.body)["sections"])
  end

  test "serves roads in a box with live levels" do
    Dir.mktmpdir do |dir|
      Transit::RoadTraffic.directory = Pathname(dir)
      Transit::RoadTraffic.fetcher = lambda do |path|
        case path
        when "v2/Road/Traffic/Section/City/Taipei" then [ { "SectionID" => "L_1", "SectionName" => "忠孝東路", "RoadName" => "忠孝東路", "RoadClass" => 6 } ]
        when "v2/Road/Traffic/SectionShape/City/Taipei" then [ { "SectionID" => "L_1", "Geometry" => "LINESTRING(121.53 25.04,121.54 25.04)" } ]
        when "v2/Road/Traffic/Live/City/Taipei" then [ { "SectionID" => "L_1", "TravelSpeed" => 12, "CongestionLevel" => "5" } ]
        else []
        end
      end
      Transit::RoadTraffic.import!(only: %w[Taipei])

      get api_traffic_roads_url, params: { bbox: "25.0,121.4,25.1,121.7", zoom: 15 }

      assert_response :success
      body = JSON.parse(response.body)
      assert body["imported"]
      row = body["sections"].first
      assert_equal "忠孝東路", row["name"]
      assert_equal 5, row["level"]
      assert_equal "Taipei:L_1", row["id"]
    end
  ensure
    Transit::RoadTraffic.fetcher = nil
    Transit::RoadTraffic.directory = nil
  end

  test "rejects a malformed roads box" do
    get api_traffic_roads_url, params: { bbox: "nope", zoom: 12 }

    assert_response :unprocessable_entity
  end
end
