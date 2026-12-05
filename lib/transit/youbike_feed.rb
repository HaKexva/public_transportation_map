# frozen_string_literal: true

require "net/http"
require "json"
require "uri"

module Transit
  # YouBike (公共自行車) stations with live counts, from the operator's public
  # feed. One file covers every city with static info and current availability,
  # so this does not spend TDX quota.
  class YoubikeFeed
    URL = "https://apis.youbike.com.tw/json/station-yb2.json"
    CACHE_KEY = "youbike_feed/v2"
    STALE_KEY = "youbike_feed/v2/stale"
    FAILED_KEY = "youbike_feed/v2/failed"
    CACHE_TTL = 2.minutes
    STALE_TTL = 1.hour
    FAILURE_TTL = 30.seconds
    OPEN_STATUS = 1
    OPEN_TIMEOUT = 10
    READ_TIMEOUT = 30

    Result = Struct.new(:stations, :stale, :error, :fetched_at, keyword_init: true) do
      def stale? = stale
    end

    class << self
      def call(cache: Rails.cache, fetcher: nil)
        new(cache:, fetcher:).call
      end

      # bbox: [min_lat, min_lng, max_lat, max_lng]
      def within(stations, bbox, limit:, area_codes: nil, region_ids: nil)
        min_lat, min_lng, max_lat, max_lng = bbox
        codes = Array(area_codes).map(&:to_s).presence
        regions = Array(region_ids).map(&:to_s).presence
        matches = stations.select do |station|
          if regions
            next false unless regions.include?(station[:region_id].to_s)
          elsif codes
            next false unless codes.include?(station[:area_code].to_s)
          end

          station[:lat].between?(min_lat, max_lat) && station[:lng].between?(min_lng, max_lng)
        end
        [ matches.first(limit), matches.length > limit ]
      end

      # Stations within radius_m of a point, nearest first.
      def near(stations, lat, lng, radius_m:, limit: 10)
        stations
          .map { |station| [ station, distance_m(lat, lng, station[:lat], station[:lng]) ] }
          .select { |(_station, meters)| meters <= radius_m }
          .sort_by { |(_station, meters)| meters }
          .first(limit)
      end

      def distance_m(lat1, lng1, lat2, lng2)
        rad = Math::PI / 180
        dlat = (lat2 - lat1) * rad
        dlng = (lng2 - lng1) * rad
        a = Math.sin(dlat / 2)**2 + Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin(dlng / 2)**2
        2 * 6_371_000.0 * Math.asin(Math.sqrt(a))
      end
    end

    def initialize(cache: Rails.cache, fetcher: nil)
      @cache = cache
      @fetcher = fetcher || method(:download)
    end

    def call
      fresh = @cache.read(CACHE_KEY)
      return Result.new(stations: fresh, stale: false, fetched_at: @cache.read("#{CACHE_KEY}/at")) if fresh

      if (failure = @cache.read(FAILED_KEY))
        return Result.new(stations: stale_value, stale: true, error: failure)
      end

      begin
        stations = normalize(@fetcher.call)
        now = Time.current
        @cache.write(CACHE_KEY, stations, expires_in: CACHE_TTL)
        @cache.write("#{CACHE_KEY}/at", now, expires_in: CACHE_TTL)
        @cache.write(STALE_KEY, stations, expires_in: STALE_TTL)
        Result.new(stations: stations, stale: false, fetched_at: now)
      rescue StandardError => e
        Rails.logger.warn("[YoubikeFeed] #{e.class}: #{e.message.to_s.truncate(160)}")
        @cache.write(FAILED_KEY, e.message.to_s.truncate(160), expires_in: FAILURE_TTL)
        Result.new(stations: stale_value, stale: true, error: e.message.to_s.truncate(160))
      end
    end

    def normalize(rows)
      raise Error, "unexpected payload" unless rows.is_a?(Array)

      rows.filter_map { |row| serialize(row) }
    end

    class Error < StandardError; end

    private

    def stale_value
      @cache.read(STALE_KEY) || []
    end

    def download
      uri = URI(URL)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        http.get(uri.request_uri, "Accept" => "application/json")
      end
      raise Error, "YouBike feed #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      JSON.parse(response.body)
    end

    def serialize(row)
      return nil unless row.is_a?(Hash)

      lat = float_or_nil(row["lat"])
      lng = float_or_nil(row["lng"])
      return nil if lat.nil? || lng.nil? || lat.zero? || lng.zero?

      detail = row["available_spaces_detail"].is_a?(Hash) ? row["available_spaces_detail"] : {}
      area_code = row["area_code"].to_s
      region = BikeShareCatalog.region_for_area_code(area_code)
      {
        id: row["station_no"].to_s,
        name: row["name_tw"].to_s.strip,
        name_en: row["name_en"].to_s.strip.presence,
        district: row["district_tw"].to_s.strip.presence,
        address: row["address_tw"].to_s.strip.presence,
        area_code: area_code.presence,
        region_id: region&.dig(:id),
        brand: region&.dig(:brand) || "youbike",
        system: region&.dig(:name) || "YouBike",
        system_en: region&.dig(:name_en) || "YouBike",
        legacy: region&.dig(:legacy),
        lat: lat,
        lng: lng,
        open: row["status"].to_i == OPEN_STATUS,
        capacity: row["parking_spaces"].to_i,
        bikes: row["available_spaces"].to_i,
        docks: row["empty_spaces"].to_i,
        bikes_by_type: {
          yb2: detail["yb2"].to_i,
          electric: detail["eyb"].to_i
        },
        updated_at: row["updated_at"].to_s.presence
      }
    end

    def float_or_nil(value)
      Float(value)
    rescue ArgumentError, TypeError
      nil
    end
  end
end
