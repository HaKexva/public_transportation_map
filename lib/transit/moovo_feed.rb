# frozen_string_literal: true

require "digest"
require "net/http"
require "nokogiri"
require "uri"

module Transit
  # Moovo dockless public bikes (彰化／雲林／花蓮) from the operator's
  # city-map pages (same source as https://www.ridemoovo.com/city_map_Changhua).
  # Geofence return — no dock counts.
  class MoovoFeed
    BASE_URL = "https://www.ridemoovo.com"
    CACHE_KEY = "moovo_feed/v2"
    STALE_KEY = "moovo_feed/v2/stale"
    FAILED_KEY = "moovo_feed/v2/failed"
    CACHE_TTL = 2.minutes
    STALE_TTL = 1.hour
    FAILURE_TTL = 30.seconds
    OPEN_TIMEOUT = 10
    READ_TIMEOUT = 30

    Result = Struct.new(:stations, :stale, :error, :fetched_at, keyword_init: true) do
      def stale? = stale
    end

    class Error < StandardError; end

    class << self
      def call(cache: Rails.cache, fetcher: nil)
        new(cache:, fetcher:).call
      end

      def within(stations, bbox, limit:, region_ids: nil)
        YoubikeFeed.within(stations, bbox, limit:, region_ids:)
      end
    end

    def initialize(cache: Rails.cache, fetcher: nil)
      @cache = cache
      @fetcher = fetcher || method(:download_page)
    end

    def call
      fresh = @cache.read(CACHE_KEY)
      return Result.new(stations: fresh, stale: false, fetched_at: @cache.read("#{CACHE_KEY}/at")) if fresh

      if (failure = @cache.read(FAILED_KEY))
        return Result.new(stations: stale_value, stale: true, error: failure)
      end

      begin
        stations = download
        now = Time.current
        @cache.write(CACHE_KEY, stations, expires_in: CACHE_TTL)
        @cache.write("#{CACHE_KEY}/at", now, expires_in: CACHE_TTL)
        @cache.write(STALE_KEY, stations, expires_in: STALE_TTL)
        Result.new(stations: stations, stale: false, fetched_at: now)
      rescue StandardError => e
        Rails.logger.warn("[MoovoFeed] #{e.class}: #{e.message.to_s.truncate(160)}")
        @cache.write(FAILED_KEY, e.message.to_s.truncate(160), expires_in: FAILURE_TTL)
        Result.new(stations: stale_value, stale: true, error: e.message.to_s.truncate(160))
      end
    end

    def normalize_page(html, region:)
      doc = Nokogiri::HTML(html.to_s)
      buttons = doc.css("[id^=city_map_TAB_BUTTON_]")
      contents = doc.css("[id^=city_map_TAB_CONTENT_]")
      towns = buttons.map { |button| button.text.to_s[/\A\s*(\S+)/, 1].to_s.presence }

      stations = []
      contents.each_with_index do |content, index|
        district = towns[index]
        content.css(".city-location-row-block").each do |row|
          station = serialize_row(row, region:, district:)
          stations << station if station
        end
      end
      stations
    end

    private

    def stale_value
      @cache.read(STALE_KEY) || []
    end

    def download
      regions = BikeShareCatalog.regions.select { |region| region[:brand].to_s == "moovo" }
      raise Error, "no_moovo_cities" if regions.empty?

      stations = []
      errors = []

      regions.each do |region|
        slug = region[:city_map].to_s
        next if slug.blank?

        begin
          html = @fetcher.call(slug)
          page_stations = normalize_page(html, region:)
          raise Error, "empty_#{slug}" if page_stations.empty?

          stations.concat(page_stations)
        rescue StandardError => e
          errors << "#{slug}: #{e.message.to_s.truncate(80)}"
          Rails.logger.warn("[MoovoFeed] #{slug} #{e.class}: #{e.message.to_s.truncate(120)}")
        end
      end

      raise Error, errors.first || "moovo_unavailable" if stations.empty? && errors.any?

      stations
    end

    def download_page(slug)
      uri = URI("#{BASE_URL}/city_map_#{slug}")
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        http.get(uri.request_uri, {
          "Accept" => "text/html",
          "User-Agent" => "public-transportation-map/moovo-feed"
        })
      end
      raise Error, "Moovo city map #{slug} #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      response.body
    end

    def serialize_row(row, region:, district:)
      cells = row.css(".city-location-td span").map { |node| node.text.to_s.strip }
      link = row.at_css("a.Google_Maps_icon")
      return nil unless link

      lat = float_or_nil(link["data-lat"])
      lng = float_or_nil(link["data-lon"])
      return nil if lat.nil? || lng.nil? || lat.zero? || lng.zero?

      code = cells[0].presence
      name = cells[1].presence
      bikes = cells[2].to_i
      return nil if name.blank?

      id_seed = [ region[:id], code, name, lat.round(5), lng.round(5) ].join(":")
      {
        id: "moovo:#{Digest::SHA1.hexdigest(id_seed)[0, 12]}",
        name: name,
        name_en: nil,
        district: district,
        address: nil,
        area_code: nil,
        region_id: region[:id],
        brand: "moovo",
        system: region[:name] || "Moovo",
        system_en: region[:name_en] || "Moovo",
        legacy: region[:legacy],
        dockless: true,
        lat: lat,
        lng: lng,
        open: true,
        capacity: [ bikes, 1 ].max,
        bikes: bikes,
        docks: nil,
        bikes_by_type: { yb2: bikes, electric: 0 },
        updated_at: nil
      }
    end

    def float_or_nil(value)
      Float(value)
    rescue ArgumentError, TypeError
      nil
    end
  end
end
