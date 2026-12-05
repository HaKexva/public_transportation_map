# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module Transit
  # Live aircraft over Taiwan from Flightradar24's public radar feed.
  # Used only for domestic AE / B7 / DA flights that match our catalog.
  # This is not the paid FR24 API; cache aggressively and fail soft.
  class Flightradar24Feed
    # Cover Kinmen / Matsu as well as Taiwan proper.
    BOUNDS = [ 26.55, 21.80, 117.95, 122.55 ].freeze # N,S,W,E
    URL = "https://data-cloud.flightradar24.com/zones/fcgi/feed.js"
    CACHE_KEY = "flightradar24/taiwan/v1"
    STALE_KEY = "flightradar24/taiwan/v1/stale"
    FAILED_KEY = "flightradar24/taiwan/v1/failed"
    CACHE_TTL = 20.seconds
    STALE_TTL = 3.minutes
    FAILURE_TTL = 30.seconds
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 12
    USER_AGENT = "Mozilla/5.0 (compatible; PublicTransportationMap/1.0)"

    # IATA airline → ICAO callsign prefix used on FR24.
    AIRLINE_ICAO = {
      "AE" => "MDA",
      "B7" => "UIA",
      "DA" => "DAO"
    }.freeze

    DOMESTIC_AIRPORTS = FlightScheduleCatalog::AIRPORTS.keys.map(&:upcase).to_set.freeze

    Result = Struct.new(:aircraft, :stale, :error, :fetched_at, keyword_init: true) do
      def stale? = stale
    end

    class Error < StandardError; end

    class << self
      def call(cache: Rails.cache, fetcher: nil)
        new(cache:, fetcher:).call
      end

      def enabled?
        ActiveModel::Type::Boolean.new.cast(ENV.fetch("FLIGHTRADAR24_ENABLED", "true"))
      end

      # "B78635" / "B7-8635" / "AE1263" → "B7-8635"
      def normalize_flight(raw)
        text = raw.to_s.upcase.gsub(/\s+/, "")
        return nil if text.blank?

        if (match = text.match(/\A([A-Z0-9]{2})-?(\d{1,4}[A-Z]?)\z/))
          return "#{match[1]}-#{match[2]}"
        end

        text
      end
    end

    def initialize(cache: Rails.cache, fetcher: nil)
      @cache = cache
      @fetcher = fetcher || method(:download)
    end

    def call
      return Result.new(aircraft: [], stale: false) unless self.class.enabled?

      fresh = @cache.read(CACHE_KEY)
      return Result.new(aircraft: fresh, stale: false, fetched_at: @cache.read("#{CACHE_KEY}/at")) if fresh

      if (failure = @cache.read(FAILED_KEY))
        return Result.new(aircraft: stale_value, stale: true, error: failure)
      end

      begin
        aircraft = normalize(@fetcher.call)
        now = Time.current
        @cache.write(CACHE_KEY, aircraft, expires_in: CACHE_TTL)
        @cache.write("#{CACHE_KEY}/at", now, expires_in: CACHE_TTL)
        @cache.write(STALE_KEY, aircraft, expires_in: STALE_TTL)
        Result.new(aircraft: aircraft, stale: false, fetched_at: now)
      rescue StandardError => e
        Rails.logger.warn("[Flightradar24Feed] #{e.class}: #{e.message.to_s.truncate(160)}")
        @cache.write(FAILED_KEY, e.message.to_s.truncate(160), expires_in: FAILURE_TTL)
        Result.new(aircraft: stale_value, stale: true, error: e.message.to_s.truncate(160))
      end
    end

    def normalize(payload)
      rows =
        case payload
        when Hash then payload
        when String then JSON.parse(payload)
        else
          raise Error, "unexpected payload"
        end

      rows.filter_map { |id, row| serialize(id, row) }
    end

    private

    def stale_value
      @cache.read(STALE_KEY) || []
    end

    def download
      uri = URI(URL)
      uri.query = URI.encode_www_form(
        bounds: BOUNDS.join(","),
        faa: 1,
        satellite: 1,
        mlat: 1,
        flarm: 1,
        adsb: 1,
        gnd: 0,
        air: 1,
        vehicles: 0,
        estimated: 1,
        maxage: 90
      )

      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        http.get(uri.request_uri, "Accept" => "application/json", "User-Agent" => USER_AGENT)
      end
      raise Error, "Flightradar24 #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      JSON.parse(response.body)
    end

    def serialize(id, row)
      return nil unless row.is_a?(Array) && row.length >= 14

      lat = float_or_nil(row[1])
      lng = float_or_nil(row[2])
      return nil if lat.nil? || lng.nil?

      flight = self.class.normalize_flight(row[13])
      origin = row[11].to_s.upcase.presence
      destination = row[12].to_s.upcase.presence
      return nil unless domestic_candidate?(flight, origin, destination)

      {
        id: id.to_s,
        icao24: row[0].to_s.downcase.presence,
        flight: flight,
        callsign: row[16].to_s.presence,
        origin: origin,
        destination: destination,
        lat: lat,
        lng: lng,
        altitude_ft: row[4].to_i,
        speed_kt: row[5].to_i,
        azimuth: sane_azimuth(row[3]),
        on_ground: row[14].to_i == 1,
        aircraft_type: row[8].to_s.presence,
        registration: row[9].to_s.presence,
        updated_at: row[10].to_i
      }
    end

    def domestic_candidate?(flight, origin, destination)
      airline = flight.to_s.split("-", 2).first
      return true if AIRLINE_ICAO.key?(airline)
      return true if origin && destination && DOMESTIC_AIRPORTS.include?(origin) && DOMESTIC_AIRPORTS.include?(destination)

      false
    end

    def sane_azimuth(value)
      deg = Float(value)
      return nil unless deg >= 0 && deg < 360

      deg
    rescue ArgumentError, TypeError
      nil
    end

    def float_or_nil(value)
      Float(value)
    rescue ArgumentError, TypeError
      nil
    end
  end
end
