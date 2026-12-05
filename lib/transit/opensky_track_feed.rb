# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module Transit
  # Real flown track of one aircraft's current flight, from the OpenSky Network
  # (anonymous /tracks endpoint, keyed by the ICAO24 hex that Flightradar24's
  # feed already gives us). Fails soft and backs off hard when rate limited.
  class OpenskyTrackFeed
    URL = "https://opensky-network.org/api/tracks/all"
    CACHE_PREFIX = "opensky/track/v1"
    FAILED_KEY = "opensky/track/v1/failed"
    CACHE_TTL = 3.minutes
    FAILURE_TTL = 2.minutes
    RATE_LIMIT_TTL = 10.minutes
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 15
    USER_AGENT = "Mozilla/5.0 (compatible; PublicTransportationMap/1.0)"

    # points: [[lat, lng, altitude_m, on_ground, epoch], ...] oldest first.
    Result = Struct.new(:points, :started_at, :error, keyword_init: true) do
      def present? = points.length >= 2
    end

    class Error < StandardError; end
    class RateLimited < Error; end

    class << self
      def call(icao24, cache: Rails.cache, fetcher: nil)
        new(cache:, fetcher:).call(icao24)
      end

      def enabled?
        ActiveModel::Type::Boolean.new.cast(ENV.fetch("OPENSKY_ENABLED", "true"))
      end
    end

    def initialize(cache: Rails.cache, fetcher: nil)
      @cache = cache
      @fetcher = fetcher || method(:download)
    end

    def call(icao24)
      hex = icao24.to_s.strip.downcase
      return empty("invalid icao24") unless hex.match?(/\A[0-9a-f]{6}\z/)
      return empty("disabled") unless self.class.enabled?

      key = "#{CACHE_PREFIX}/#{hex}"
      cached = @cache.read(key)
      return cached if cached

      if (failure = @cache.read(FAILED_KEY))
        return empty(failure)
      end

      begin
        result = normalize(@fetcher.call(hex))
        @cache.write(key, result, expires_in: CACHE_TTL)
        result
      rescue RateLimited => e
        @cache.write(FAILED_KEY, e.message, expires_in: RATE_LIMIT_TTL)
        empty(e.message)
      rescue StandardError => e
        Rails.logger.warn("[OpenskyTrackFeed] #{e.class}: #{e.message.to_s.truncate(160)}")
        @cache.write(FAILED_KEY, e.message.to_s.truncate(160), expires_in: FAILURE_TTL)
        empty(e.message.to_s.truncate(160))
      end
    end

    def normalize(payload)
      data = payload.is_a?(String) ? JSON.parse(payload) : payload
      raise Error, "unexpected payload" unless data.is_a?(Hash)

      points = Array(data["path"]).filter_map do |row|
        next unless row.is_a?(Array) && row.length >= 3

        lat = float_or_nil(row[1])
        lng = float_or_nil(row[2])
        next if lat.nil? || lng.nil?

        [ lat, lng, float_or_nil(row[3]), row[5] == true, row[0].to_i ]
      end.sort_by(&:last)

      Result.new(points: points, started_at: data["startTime"]&.to_i)
    end

    private

    def empty(error)
      Result.new(points: [], started_at: nil, error: error)
    end

    def download(icao24)
      uri = URI(URL)
      uri.query = URI.encode_www_form(icao24: icao24, time: 0)

      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        http.get(uri.request_uri, "Accept" => "application/json", "User-Agent" => USER_AGENT)
      end
      raise RateLimited, "OpenSky rate limited" if response.code.to_i == 429
      # 404 = the aircraft has no track right now (e.g. just landed); not an outage.
      return { "path" => [] } if response.code.to_i == 404
      raise Error, "OpenSky #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      JSON.parse(response.body)
    end

    def float_or_nil(value)
      Float(value)
    rescue ArgumentError, TypeError
      nil
    end
  end
end
