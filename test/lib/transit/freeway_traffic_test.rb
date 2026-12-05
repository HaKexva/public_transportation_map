# frozen_string_literal: true

require "test_helper"

class Transit::FreewayTrafficTest < ActiveSupport::TestCase
  SECTION_XML = <<~XML
    <SectionList xmlns="http://traffic.transportdata.tw/standard/traffic/schema/">
      <Sections>
        <Section><SectionID>0001</SectionID><SectionName>國道1號(基隆端到基隆)</SectionName><RoadName>國道1號</RoadName><RoadDirection>S</RoadDirection><SpeedLimit>100</SpeedLimit></Section>
        <Section><SectionID>0003</SectionID><SectionName>國道1號(基隆到八堵)</SectionName><RoadName>國道1號</RoadName><RoadDirection>S</RoadDirection><SpeedLimit>100</SpeedLimit></Section>
        <Section><SectionID>0009</SectionID><SectionName>沒有形狀的路段</SectionName><RoadName>國道1號</RoadName><RoadDirection>N</RoadDirection><SpeedLimit>100</SpeedLimit></Section>
      </Sections>
    </SectionList>
  XML

  SHAPE_XML = <<~XML
    <SectionShapeList xmlns="http://traffic.transportdata.tw/standard/traffic/schema/">
      <SectionShapes>
        <SectionShape><SectionID>0001</SectionID><Geometry>LINESTRING(121.73528 25.12235,121.73529 25.12236,121.73600 25.12300,121.74000 25.12500)</Geometry></SectionShape>
        <SectionShape><SectionID>0003</SectionID><Geometry>LINESTRING(121.74000 25.12500,121.75000 25.13000)</Geometry></SectionShape>
      </SectionShapes>
    </SectionShapeList>
  XML

  LIVE_XML = <<~XML
    <LiveTrafficList xmlns="http://traffic.transportdata.tw/standard/traffic/schema/">
      <UpdateTime>2026-12-03T21:35:00+08:00</UpdateTime>
      <LiveTraffics>
        <LiveTraffic><SectionID>0001</SectionID><TravelTime>53</TravelTime><TravelSpeed>72</TravelSpeed><CongestionLevel>2</CongestionLevel></LiveTraffic>
        <LiveTraffic><SectionID>0003</SectionID><TravelTime>90</TravelTime><TravelSpeed>18</TravelSpeed><CongestionLevel>5</CongestionLevel></LiveTraffic>
      </LiveTraffics>
    </LiveTrafficList>
  XML

  teardown { Transit::FreewayTraffic.fetcher = nil }

  def serve(live: LIVE_XML)
    Transit::FreewayTraffic.fetcher = lambda do |name|
      { "Section" => SECTION_XML, "SectionShape" => SHAPE_XML, "LiveTraffic" => live }.fetch(name)
    end
  end

  test "joins section names with their shapes and drops sections without one" do
    serve
    sections = Transit::FreewayTraffic.build_sections

    assert_equal %w[0001 0003], sections.map { |section| section["id"] }
    first = sections.first
    assert_equal "國道1號(基隆端到基隆)", first["name"]
    assert_equal "S", first["direction"]
    assert_equal 100, first["limit"]
    assert first["coords"].all? { |lat, lon| lat.between?(24, 26) && lon.between?(121, 122) }
  end

  test "thins points closer than the minimum gap but keeps both ends" do
    coords = Transit::FreewayTraffic.parse_linestring("LINESTRING(121.73528 25.12235,121.73529 25.12236,121.74000 25.12500)")

    assert_equal [ [ 25.12235, 121.73528 ], [ 25.125, 121.74 ] ], coords
  end

  test "parses speed, level and travel time per section" do
    live = Transit::FreewayTraffic.parse_live(LIVE_XML)

    assert_equal "2026-12-03T21:35:00+08:00", live["updated_at"]
    assert_equal({ "speed" => 72, "level" => 2, "minutes" => 53 }, live["sections"]["0001"])
    assert_equal 5, live["sections"]["0003"]["level"]
  end

  test "an empty live feed is an error, not an all-clear" do
    assert_raises(JSON::ParserError) do
      Transit::FreewayTraffic.parse_live("<LiveTrafficList><LiveTraffics/></LiveTrafficList>")
    end
  end
end
