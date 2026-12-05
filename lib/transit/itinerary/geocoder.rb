# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module Transit
  module Itinerary
    # Server-side address lookup. The Maps JavaScript key stays out of this call's response.
    class Geocoder
      ENDPOINT = "https://maps.googleapis.com/maps/api/geocode/json"
      DEFAULT_LIMIT = 5
      CITY_SUFFIX = /[市縣]\z/
      DISTRICT_SUFFIX = /[鄉鎮市區]\z/
      VILLAGE_SUFFIX = /[里村]\z/

      def self.lookup(query, api_key: GoogleMaps.api_key)
        search(query, limit: 1, api_key:).first&.slice("lat", "lon", "name")
      end

      # lat/lon → "臺北市大安區" (county/city + township/district). Cached heavily
      # so itinerary autocomplete can annotate bus poles without re-hitting Google.
      def self.reverse(lat, lon, api_key: GoogleMaps.api_key)
        return nil if lat.blank? || lon.blank? || api_key.blank?

        lat_f = lat.to_f
        lon_f = lon.to_f
        result = Transit::StaleCache.fetch(reverse_cache_key(lat_f, lon_f), expires_in: 30.days, stale_for: 90.days) do
          fetch_reverse(lat_f, lon_f, api_key)
        end
        result.value
      end

      # Autocomplete path: never block on Google — only return a prior reverse hit.
      def self.reverse_cached(lat, lon)
        return nil if lat.blank? || lon.blank?

        lat_f = lat.to_f
        lon_f = lon.to_f
        key = ActiveSupport::Cache.expand_cache_key(reverse_cache_key(lat_f, lon_f))
        Rails.cache.read(key) || Rails.cache.read("#{key}/stale")
      end

      def self.reverse_cache_key(lat, lon)
        [ "geocoder/reverse/v1", lat.to_f.round(3), lon.to_f.round(3) ]
      end

      # A key Google refuses (billing off, API not enabled, quota) would cost
      # every keystroke a wasted round trip before the OSM fallback runs.
      DENIED_STATUSES = %w[REQUEST_DENIED OVER_DAILY_LIMIT OVER_QUERY_LIMIT].freeze
      DENIED_BACKOFF = 10.minutes

      def self.denied?
        @denied_until.present? && Time.current < @denied_until
      end

      def self.reset_denied!
        @denied_until = nil
      end

      def self.search(query, limit: DEFAULT_LIMIT, api_key: GoogleMaps.api_key)
        return [] if query.blank? || api_key.blank?
        return [] if denied?

        uri = URI(ENDPOINT)
        uri.query = URI.encode_www_form(
          address: query,
          key: api_key,
          language: "zh-TW",
          region: "tw",
          components: "country:TW"
        )
        response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 5) do |http|
          http.request(Net::HTTP::Get.new(uri))
        end
        return [] unless response.is_a?(Net::HTTPSuccess)

        payload = JSON.parse(response.body)
        @denied_until = Time.current + DENIED_BACKOFF if DENIED_STATUSES.include?(payload["status"])
        return [] unless payload["status"] == "OK"

        Array(payload["results"]).first(limit).filter_map { |result| serialize(result, query) }
      rescue StandardError
        []
      end

      def self.serialize(result, query)
        location = result&.dig("geometry", "location")
        return unless location

        admin = admin_label(result["address_components"])
        name = display_name(result, query, admin)
        {
          "lat" => location["lat"].to_f,
          "lon" => location["lng"].to_f,
          "name" => name,
          "admin" => admin,
          "kind" => "place",
          "place_id" => result["place_id"].presence,
          "types" => Array(result["types"])
        }.compact
      end

      def self.admin_label(components, villages: true)
        rows = Array(components)
        city = component_named(rows, "administrative_area_level_1") ||
          first_matching(rows, CITY_SUFFIX)
        district = district_name(rows, city)
        parts = [ city, district ]
        parts << village_name(rows, city, district) if villages
        parts.compact_blank.join
      end

      def self.area_label(components)
        admin_label(components, villages: false)
      end

      def self.fetch_reverse(lat, lon, api_key)
        uri = URI(ENDPOINT)
        uri.query = URI.encode_www_form(
          latlng: "#{lat},#{lon}",
          key: api_key,
          language: "zh-TW",
          result_type: "administrative_area_level_3|administrative_area_level_2|locality"
        )
        response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 3, read_timeout: 3) do |http|
          http.request(Net::HTTP::Get.new(uri))
        end
        return nil unless response.is_a?(Net::HTTPSuccess)

        payload = JSON.parse(response.body)
        return nil unless payload["status"] == "OK"

        result = Array(payload["results"]).first
        admin = area_label(result&.dig("address_components"))
        return nil if admin.blank?

        {
          "lat" => lat,
          "lon" => lon,
          "admin" => admin,
          "kind" => "area"
        }
      end

      def self.district_name(rows, city)
        candidates = [
          component_named(rows, "administrative_area_level_2"),
          component_named(rows, "administrative_area_level_3"),
          component_named(rows, "locality"),
          component_named(rows, "sublocality"),
          component_named(rows, "sublocality_level_1")
        ].compact_blank.uniq
        candidates.find { |name| name != city && name.match?(DISTRICT_SUFFIX) && !name.match?(VILLAGE_SUFFIX) }
      end

      def self.village_name(rows, city, district)
        candidates = rows.filter_map { |row| row["long_name"].to_s.presence }
        candidates.find do |name|
          name != city && name != district && name.match?(VILLAGE_SUFFIX)
        end
      end

      def self.component_named(rows, type)
        rows.find { |row| Array(row["types"]).include?(type) }&.dig("long_name").presence
      end

      def self.first_matching(rows, pattern)
        rows.filter_map { |row| row["long_name"].to_s.presence }.find { |name| name.match?(pattern) }
      end

      def self.display_name(result, query, admin)
        raw = result["formatted_address"].to_s
        name = raw
          .sub(/\A\d{3,5}\s*/, "")
          .sub(/\A台灣/, "")
          .sub(/\ATaiwan,?\s*/i, "")
          .strip
        name = name.split(",", 2).first.to_s.strip
        if admin.present? && name.start_with?(admin)
          remainder = name.delete_prefix(admin).sub(/\A[,\s]+/, "").strip
          return remainder if remainder.present?
        end
        return query.to_s if name.blank? || name == admin

        name
      end
      private_class_method :serialize, :admin_label, :area_label, :fetch_reverse, :district_name,
        :village_name, :component_named, :first_matching, :display_name, :reverse_cache_key
    end
  end
end
