# frozen_string_literal: true

require "cgi"
require "json"
require "net/http"
require "uri"

module Transit
  # Live AIS vessel positions for Taiwan ferry matching.
  #
  # Prefer MarineTraffic's official API when MARINETRAFFIC_API_KEY is set.
  # The public map-tile endpoint is Cloudflare-gated from most servers, so the
  # free fallback is 航港局's Taiwan AIS GeoJSON (same class of AIS fixes).
  class MarineTrafficFeed
    MOT_AIS_URL = "https://mpbais.motcmpb.gov.tw/aismpb/tools/geojsonais.ashx"
    MT_API_BASE = "https://services.marinetraffic.com/api/exportvessels"
    # Cover Kinmen / Matsu as well as Taiwan proper.
    BOUNDS = { north: 26.55, south: 21.80, west: 117.95, east: 122.55 }.freeze
    CACHE_KEY = "marine_traffic/taiwan/v1"
    STALE_KEY = "marine_traffic/taiwan/v1/stale"
    FAILED_KEY = "marine_traffic/taiwan/v1/failed"
    CACHE_TTL = 30.seconds
    STALE_TTL = 5.minutes
    FAILURE_TTL = 45.seconds
    OPEN_TIMEOUT = 8
    READ_TIMEOUT = 45
    USER_AGENT = "Mozilla/5.0 (compatible; PublicTransportationMap/1.0)"

    Result = Struct.new(:vessels, :stale, :error, :provider, :fetched_at, keyword_init: true) do
      def stale? = stale
    end

    class Error < StandardError; end

    class << self
      def call(cache: Rails.cache, fetcher: nil)
        new(cache:, fetcher:).call
      end

      def enabled?
        ActiveModel::Type::Boolean.new.cast(ENV.fetch("MARINETRAFFIC_ENABLED", "true"))
      end

      def api_key
        ENV["MARINETRAFFIC_API_KEY"].to_s.presence
      end
    end

    def initialize(cache: Rails.cache, fetcher: nil)
      @cache = cache
      @fetcher = fetcher
    end

    def call
      return Result.new(vessels: [], stale: false, provider: nil) unless self.class.enabled?

      fresh = @cache.read(CACHE_KEY)
      if fresh
        return Result.new(
          vessels: fresh[:vessels],
          stale: false,
          provider: fresh[:provider],
          fetched_at: @cache.read("#{CACHE_KEY}/at")
        )
      end

      if (failure = @cache.read(FAILED_KEY))
        stale = @cache.read(STALE_KEY)
        return Result.new(
          vessels: stale&.dig(:vessels) || [],
          stale: true,
          error: failure,
          provider: stale&.dig(:provider)
        )
      end

      begin
        payload = (@fetcher || method(:download)).call
        vessels = normalize(payload[:rows], provider: payload[:provider])
        packed = { vessels: vessels, provider: payload[:provider] }
        now = Time.current
        @cache.write(CACHE_KEY, packed, expires_in: CACHE_TTL)
        @cache.write("#{CACHE_KEY}/at", now, expires_in: CACHE_TTL)
        @cache.write(STALE_KEY, packed, expires_in: STALE_TTL)
        Result.new(vessels: vessels, stale: false, provider: payload[:provider], fetched_at: now)
      rescue StandardError => e
        Rails.logger.warn("[MarineTrafficFeed] #{e.class}: #{e.message.to_s.truncate(160)}")
        @cache.write(FAILED_KEY, e.message.to_s.truncate(160), expires_in: FAILURE_TTL)
        stale = @cache.read(STALE_KEY)
        Result.new(
          vessels: stale&.dig(:vessels) || [],
          stale: true,
          error: e.message.to_s.truncate(160),
          provider: stale&.dig(:provider)
        )
      end
    end

    def normalize(rows, provider:)
      Array(rows).filter_map { |row| serialize(row, provider: provider) }
    end

    private

    def download
      if self.class.api_key
        { provider: "marinetraffic", rows: download_marinetraffic_api }
      else
        { provider: "mot_ais", rows: download_mot_ais }
      end
    end

    def download_mot_ais
      uri = URI(MOT_AIS_URL)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        http.get(
          uri.request_uri,
          "Accept" => "application/json",
          "User-Agent" => USER_AGENT,
          "Referer" => "https://mpbais.motcmpb.gov.tw/"
        )
      end
      raise Error, "MOT AIS #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      data = JSON.parse(response.body)
      Array(data["features"]).filter_map do |feature|
        props = feature.is_a?(Hash) ? feature["properties"] : nil
        next unless props.is_a?(Hash)

        coords = feature.dig("geometry", "coordinates")
        props.merge(
          "LAT" => props["Latitude"] || coords&.dig(1),
          "LON" => props["Longitude"] || coords&.dig(0),
          "SHIPNAME" => props["ShipName"],
          "MMSI" => props["MMSI"],
          "SHIPTYPE" => props["Ship_and_Cargo_Type"],
          "SPEED" => props["SOG"],
          "COURSE" => props["COG"],
          "CALLSIGN" => props["Call_Sign"],
          "IMO" => props["IMO_Number"]
        )
      end
    end

    def download_marinetraffic_api
      key = self.class.api_key
      uri = URI("#{MT_API_BASE}/#{CGI.escape(key)}")
      uri.query = URI.encode_www_form(
        v: 8,
        timespan: 20,
        protocol: "jsono",
        MSGTYPE: "simple",
        MINLAT: BOUNDS[:south],
        MAXLAT: BOUNDS[:north],
        MINLON: BOUNDS[:west],
        MAXLON: BOUNDS[:east]
      )
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        http.get(uri.request_uri, "Accept" => "application/json", "User-Agent" => USER_AGENT)
      end
      raise Error, "MarineTraffic #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      data = JSON.parse(response.body)
      raise Error, Array(data["errors"]).map { |e| e["detail"] }.join(", ").presence || "MarineTraffic error" if data.is_a?(Hash) && data["errors"]

      rows =
        case data
        when Array then data
        when Hash then data["DATA"] || data["data"] || []
        else []
        end
      Array(rows)
    end

    def serialize(row, provider:)
      return nil unless row.is_a?(Hash)

      lat = float_or_nil(row["LAT"] || row["lat"] || row["Latitude"])
      lng = float_or_nil(row["LON"] || row["lon"] || row["Longitude"] || row["LNG"])
      return nil if lat.nil? || lng.nil?
      return nil unless in_bounds?(lat, lng)

      name = row["SHIPNAME"].to_s.strip.presence || row["ShipName"].to_s.strip.presence
      mmsi = row["MMSI"].to_s.strip.presence
      ship_type = Integer(row["SHIPTYPE"] || row["Ship_and_Cargo_Type"] || 0, exception: false) || 0
      # MarineTraffic SPEED is knots×10 in some API versions; MOT SOG is knots.
      speed_raw = float_or_nil(row["SPEED"] || row["SOG"]) || 0.0
      speed_kt = provider == "marinetraffic" && speed_raw > 50 ? speed_raw / 10.0 : speed_raw

      {
        id: (mmsi.presence || row["SHIP_ID"] || "#{lat},#{lng}").to_s,
        name: name,
        mmsi: mmsi,
        imo: row["IMO"].to_s.strip.presence,
        callsign: row["CALLSIGN"].to_s.strip.presence,
        ship_type: ship_type,
        lat: lat,
        lng: lng,
        speed_kt: speed_kt,
        azimuth: sane_azimuth(row["COURSE"] || row["COG"] || row["HEADING"]),
        provider: provider
      }
    end

    def in_bounds?(lat, lng)
      lat.between?(BOUNDS[:south], BOUNDS[:north]) && lng.between?(BOUNDS[:west], BOUNDS[:east])
    end

    def sane_azimuth(value)
      deg = Float(value)
      return nil unless deg >= 0 && deg < 360

      deg
    rescue ArgumentError, TypeError
      nil
    end

    def float_or_nil(value)
      return nil if value.nil? || value.to_s.strip.empty?

      Float(value)
    rescue ArgumentError, TypeError
      nil
    end
  end
end
