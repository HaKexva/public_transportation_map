# frozen_string_literal: true

require "nokogiri"

module Transit
  # Live congestion on the national freeways (國道), from the Freeway Bureau's
  # open TDCS data — no key needed. Two feeds:
  #   * static: section names + shapes, refreshed daily
  #   * live:   one speed / congestion level per section every minute
  # The map draws the static shapes once and recolours them from the live
  # feed. Levels follow the bureau's table for 國道 (by speed): 1 順暢 (80+),
  # 2–3 車多 (40–79), 4–5 壅塞 (<40), -1 道路封閉.
  module FreewayTraffic
    BASE_URL = "https://tisvcloud.freeway.gov.tw/history/motc20"
    LIVE_TTL = 60.seconds
    LIVE_STALE = 30.minutes
    STATIC_TTL = 1.day
    STATIC_STALE = 14.days
    OPEN_TIMEOUT = 3
    LIVE_READ_TIMEOUT = 8
    STATIC_READ_TIMEOUT = 25
    MIN_POINT_GAP_METERS = 8

    class << self
      # Tests inject ->(name) { xml_string } for "Section", "SectionShape", "LiveTraffic".
      attr_accessor :fetcher
    end

    module_function

    # [{ "id", "name", "road", "direction", "limit", "coords" => [[lat, lon], ...] }]
    def sections
      result = StaleCache.fetch(
        [ "freeway_traffic/sections/v1" ], expires_in: STATIC_TTL, stale_for: STATIC_STALE
      ) { build_sections }
      Array(result.value)
    end

    # { "updated_at" => iso8601, "sections" => { id => { "speed", "level", "minutes" } } }
    def live
      result = StaleCache.fetch(
        [ "freeway_traffic/live/v1" ], expires_in: LIVE_TTL, stale_for: LIVE_STALE
      ) { parse_live(fetch_xml("LiveTraffic", LIVE_READ_TIMEOUT)) }
      result.value || { "updated_at" => nil, "sections" => {} }
    end

    def build_sections
      details = parse_section_details(fetch_xml("Section", STATIC_READ_TIMEOUT))
      shapes = parse_shapes(fetch_xml("SectionShape", STATIC_READ_TIMEOUT))
      details.filter_map do |id, detail|
        coords = shapes[id]
        next if coords.blank? || coords.length < 2

        detail.merge("id" => id, "coords" => coords)
      end
    end

    def parse_section_details(xml)
      doc = document(xml)
      doc.xpath("//Section").each_with_object({}) do |node, memo|
        id = node.at_xpath("SectionID")&.text.to_s.strip
        next if id.empty?

        memo[id] = {
          "name" => node.at_xpath("SectionName")&.text.to_s.strip,
          "road" => node.at_xpath("RoadName")&.text.to_s.strip,
          "direction" => node.at_xpath("RoadDirection")&.text.to_s.strip,
          "limit" => node.at_xpath("SpeedLimit")&.text.to_i
        }
      end
    end

    def parse_shapes(xml)
      document(xml).xpath("//SectionShape").each_with_object({}) do |node, memo|
        id = node.at_xpath("SectionID")&.text.to_s.strip
        coords = parse_linestring(node.at_xpath("Geometry")&.text)
        memo[id] = coords if id.present? && coords.length >= 2
      end
    end

    # "LINESTRING(121.7 25.1,121.8 25.2)" -> [[25.1, 121.7], [25.2, 121.8]],
    # dropping points closer than MIN_POINT_GAP_METERS to keep the payload small.
    def parse_linestring(text)
      body = text.to_s[/\((.*)\)/m, 1].to_s
      points = body.split(",").filter_map do |pair|
        lon, lat = pair.strip.split(/\s+/).map { |value| Float(value, exception: false) }
        [ lat.round(5), lon.round(5) ] if lat && lon
      end
      thin(points)
    end

    def thin(points)
      thin_by(points, MIN_POINT_GAP_METERS)
    end

    def thin_by(points, gap)
      return points if points.length <= 2

      kept = [ points.first ]
      points[1..-2].each do |lat, lon|
        last = kept.last
        kept << [ lat, lon ] if Itinerary::Geometry.meters(last[0], last[1], lat, lon) >= gap
      end
      kept << points.last
    end

    def parse_live(xml)
      doc = document(xml)
      sections = doc.xpath("//LiveTraffic").each_with_object({}) do |node, memo|
        id = node.at_xpath("SectionID")&.text.to_s.strip
        next if id.empty?

        speed = node.at_xpath("TravelSpeed")&.text.to_i
        level = node.at_xpath("CongestionLevel")&.text.to_i
        memo[id] = {
          "speed" => speed,
          "level" => level,
          "minutes" => node.at_xpath("TravelTime")&.text.to_i
        }
      end
      raise JSON::ParserError, "freeway live traffic is empty" if sections.empty?

      { "updated_at" => doc.at_xpath("//UpdateTime")&.text, "sections" => sections }
    end

    def document(xml)
      doc = Nokogiri::XML(xml.to_s) { |config| config.nonet }
      doc.remove_namespaces!
      doc
    end

    def fetch_xml(name, read_timeout)
      return fetcher.call(name) if fetcher

      uri = URI("#{BASE_URL}/#{name}.xml")
      response = KeepAliveHttp.get(uri, open_timeout: OPEN_TIMEOUT, read_timeout:)
      raise JSON::ParserError, "freeway #{name} http #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      response.body.to_s.force_encoding(Encoding::UTF_8)
    end
  end
end
