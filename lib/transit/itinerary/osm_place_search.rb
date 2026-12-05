# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module Transit
  module Itinerary
    # Non-stop places (landmarks, shops, schools, addresses…) for itinerary
    # origin/destination suggestions, from OpenStreetMap — no API key needed.
    # Google Geocoder stays primary when GOOGLE_MAPS_API_KEY is set (better
    # Taiwan POI coverage); this is the fallback so navigation does not
    # degrade to "bus stops only" without a key.
    #
    # Photon (Komoot) is built for autocomplete and answers first; Nominatim
    # is the fallback when Photon has no hit or is unreachable. Results are
    # cached server-side (StaleCache) so keystroke searches do not hammer
    # either service, and bus_stop features are dropped — bus poles already
    # come from BusStopSearch / the itinerary graph.
    module OsmPlaceSearch
      DEFAULT_LIMIT = 5
      PHOTON_URL = "https://photon.komoot.io"
      NOMINATIM_URL = "https://nominatim.openstreetmap.org"
      # Taiwan incl. Penghu / Kinmen / Matsu, as lon,lat,lon,lat for Photon.
      TAIWAN_BBOX = "118.0,21.0,122.5,25.6"
      CACHE_TTL = 7.days
      STALE_TTL = 30.days
      OPEN_TIMEOUT = 2
      READ_TIMEOUT = 3
      USER_AGENT = "public-transportation-map/1.0 (itinerary place search; server-side)"
      BUS_STOP_TYPES = %w[bus_stop].freeze

      module_function

      def enabled?
        ENV["OSM_PLACE_SEARCH_ENABLED"] != "0"
      end

      # Same shape as Geocoder.search hits so PlaceResolver / LayerPlaceSearch
      # can consume either source interchangeably.
      def search(query, limit: DEFAULT_LIMIT)
        return [] unless enabled?

        text = query.to_s.strip
        return [] if text.length < 2

        result = Transit::StaleCache.fetch(
          cache_key(text, limit),
          expires_in: CACHE_TTL,
          stale_for: STALE_TTL
        ) { fetch_places(text, limit) }
        # Photon/Nominatim often return the same named place as both a
        # relation and its member ways — keep the first (best-ranked) hit.
        Array(result.value).uniq { |place| [ BusStopSearch.normalize(place["name"]), place["admin"].to_s ] }
      rescue StandardError => e
        Rails.logger.warn("[OsmPlaceSearch] #{e.class}: #{e.message.to_s.truncate(160)}")
        []
      end

      def cache_key(query, limit)
        [ "osm_place_search/v1", BusStopSearch.normalize(query), limit.to_i ]
      end

      # nil = service errored (do not cache as "no places"); [] = no hit.
      def fetch_places(query, limit)
        photon = fetch_photon(query, limit)
        return photon if photon&.any?

        nominatim = fetch_nominatim(query, limit)
        return nominatim if nominatim&.any?
        return [] if photon || nominatim

        raise JSON::ParserError, "osm place search unavailable"
      end

      def fetch_photon(query, limit)
        uri = URI("#{photon_base}/api/")
        uri.query = URI.encode_www_form(q: query, limit: limit.to_i, bbox: TAIWAN_BBOX)
        payload = http_json(uri)
        return nil unless payload.is_a?(Hash)

        Array(payload["features"]).filter_map { |feature| serialize_photon(feature, query) }.first(limit.to_i)
      rescue StandardError => e
        Rails.logger.warn("[OsmPlaceSearch] photon #{e.class}: #{e.message.to_s.truncate(160)}")
        nil
      end

      def fetch_nominatim(query, limit)
        uri = URI("#{nominatim_base}/search")
        uri.query = URI.encode_www_form(
          q: query,
          format: "jsonv2",
          countrycodes: "tw",
          limit: limit.to_i,
          addressdetails: "1",
          "accept-language": "zh-TW"
        )
        payload = http_json(uri)
        return nil unless payload.is_a?(Array)

        payload.filter_map { |row| serialize_nominatim(row, query) }.first(limit.to_i)
      rescue StandardError => e
        Rails.logger.warn("[OsmPlaceSearch] nominatim #{e.class}: #{e.message.to_s.truncate(160)}")
        nil
      end

      def serialize_photon(feature, query)
        props = feature["properties"] || {}
        return if props["countrycode"].present? && props["countrycode"].to_s.casecmp?("TW") == false
        return if bus_stop?(props["osm_key"], props["osm_value"])

        coords = feature.dig("geometry", "coordinates")
        return unless coords.is_a?(Array) && coords.length >= 2

        name = props["name"].presence || photon_fallback_name(props) || query
        admin = [ props["city"], props["district"] ].compact_blank.join
        {
          "name" => name,
          "lat" => coords[1].to_f,
          "lon" => coords[0].to_f,
          "admin" => admin.presence,
          "kind" => "place",
          "place_id" => osm_place_id(props["osm_type"], props["osm_id"]),
          "types" => [ props["osm_key"], props["osm_value"] ].compact_blank,
          "source" => "osm"
        }.compact
      end

      def serialize_nominatim(row, query)
        return if row["country_code"].present? && row["country_code"].to_s.casecmp?("tw") == false
        return if bus_stop?(row["category"], row["type"])

        lat = row["lat"].to_f
        lon = row["lon"].to_f
        return if lat.zero? || lon.zero?

        address = row["address"] || {}
        city = address["city"] || address["town"] || address["state"]
        district = address["suburb"] || address["county"]
        name = row["name"].presence || row["display_name"].to_s.split(",", 2).first.to_s.strip.presence || query
        {
          "name" => name,
          "lat" => lat,
          "lon" => lon,
          "admin" => [ city, district ].compact_blank.join.presence,
          "kind" => "place",
          "place_id" => osm_place_id(row["osm_type"], row["osm_id"]),
          "types" => [ row["category"], row["type"] ].compact_blank,
          "source" => "osm"
        }.compact
      end

      def photon_fallback_name(props)
        street = props["street"].presence
        return if street.nil?

        [ props["housenumber"], street ].compact_blank.join(" ")
      end

      def bus_stop?(key, value)
        key.to_s == "highway" && BUS_STOP_TYPES.include?(value.to_s)
      end

      def osm_place_id(type, id)
        return if type.blank? || id.blank?

        "osm:#{type}:#{id}"
      end

      def photon_base
        (ENV["PHOTON_URL"].presence || PHOTON_URL).to_s.sub(%r{/+\z}, "")
      end

      def nominatim_base
        (ENV["NOMINATIM_URL"].presence || NOMINATIM_URL).to_s.sub(%r{/+\z}, "")
      end

      def http_json(uri)
        response = Transit::KeepAliveHttp.get(
          uri,
          headers: { "User-Agent" => USER_AGENT, "Accept" => "application/json" },
          open_timeout: OPEN_TIMEOUT,
          read_timeout: READ_TIMEOUT
        )
        raise JSON::ParserError, "osm place search http #{response.code}" unless response.is_a?(Net::HTTPSuccess)

        JSON.parse(response.body)
      end
    end
  end
end
