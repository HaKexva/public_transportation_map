# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module Transit
  module Itinerary
    # Street-following walk / bike geometry via OSRM (OpenStreetMap).
    #
    # Walking must follow the sidewalk / footway geometry and YouBike must
    # prefer a cycleway (including a sidewalk with a bike lane), not the
    # carriageway centreline. That is why this cannot use
    # router.project-osrm.org: the public demo only serves a *driving*
    # profile, so asking it for "foot"/"bike" silently returns the car
    # route (verified: all three profiles return identical driving steps
    # on 松智路). The defaults below are the OSM community instances
    # that actually build foot/bike graphs from OSM footway/cycleway
    # ways, so the drawn line sits on the sidewalk / bike lane itself.
    # For production, self-host OSRM with foot + bike Lua profiles and
    # point OSRM_URL (one instance serving both profiles) or
    # OSRM_FOOT_URL / OSRM_BIKE_URL at it.
    # Falls back to nil so callers can keep a straight chord when offline.
    module StreetPath
      DEFAULT_FOOT_URL = "https://routing.openstreetmap.de/routed-foot"
      DEFAULT_BIKE_URL = "https://routing.openstreetmap.de/routed-bike"
      # Back-compat alias (foot is the historical default profile).
      DEFAULT_URL = DEFAULT_FOOT_URL
      # Taxi / shuttle hops follow the carriageway. The public OSRM demo only
      # serves driving, which is exactly what is needed here.
      DEFAULT_CAR_URL = "https://router.project-osrm.org"
      PROFILES = {
        "foot" => "foot",
        "walk" => "foot",
        "bike" => "bike",
        "cycling" => "bike",
        "car" => "car",
        "driving" => "car",
        "taxi" => "car"
      }.freeze
      # OSRM step mode a real foot/bike graph returns. A car-only server
      # answers with "driving" steps — those must never be drawn for a
      # pedestrian or a YouBike rider.
      EXPECTED_MODES = {
        "foot" => "walking",
        "bike" => "cycling",
        "car" => "driving"
      }.freeze
      CACHE_TTL = 14.days
      STALE_TTL = 60.days
      OPEN_TIMEOUT = 2
      READ_TIMEOUT = 6
      MAX_POINTS = 1_200
      MIN_METERS = 25

      class << self
        # Tests inject a callable: ->(profile, from_lat, from_lon, to_lat, to_lon) { ... }
        attr_accessor :fetcher
      end

      module_function

      def enabled?
        return false if ENV["STREET_PATH_ENABLED"] == "0"
        return false if Rails.env.test? && ENV["STREET_PATH_ENABLED"] != "1" && fetcher.nil?

        true
      end

      # Returns { "geometry" => [[lat, lon], ...], "meters" => Float,
      # "profile" => "foot"/"bike", "street_names" => [...] } or nil.
      def route(from_lat, from_lon, to_lat, to_lon, profile: "foot")
        return nil unless enabled?

        from_lat = from_lat.to_f
        from_lon = from_lon.to_f
        to_lat = to_lat.to_f
        to_lon = to_lon.to_f
        return nil unless usable_point?(from_lat, from_lon) && usable_point?(to_lat, to_lon)

        chord_m = Geometry.meters(from_lat, from_lon, to_lat, to_lon)
        return nil if chord_m < MIN_METERS

        osrm_profile = PROFILES[profile.to_s] || "foot"
        key = cache_key(osrm_profile, from_lat, from_lon, to_lat, to_lon)
        result = Transit::StaleCache.fetch(key, expires_in: CACHE_TTL, stale_for: STALE_TTL) do
          if fetcher
            fetcher.call(osrm_profile, from_lat, from_lon, to_lat, to_lon)
          else
            fetch_osrm(osrm_profile, from_lat, from_lon, to_lat, to_lon)
          end
        end
        payload = result.value
        return nil unless payload.is_a?(Hash) && Array(payload["geometry"]).length >= 2

        payload
      rescue StandardError => e
        Rails.logger.warn("[StreetPath] #{e.class}: #{e.message.to_s.truncate(160)}")
        nil
      end

      def latlngs(from_lat, from_lon, to_lat, to_lon, profile: "foot")
        route(from_lat, from_lon, to_lat, to_lon, profile:)&.fetch("geometry", nil)
      end

      # One shared self-hosted instance wins for both profiles; otherwise
      # each profile has its own endpoint (foot and bike graphs differ).
      def base_url(profile)
        shared = ENV["OSRM_URL"].presence
        return shared.sub(%r{/+\z}, "") if shared
        return (ENV["OSRM_CAR_URL"].presence || DEFAULT_CAR_URL).sub(%r{/+\z}, "") if profile.to_s == "car"

        per_profile = profile.to_s == "bike" ? ENV["OSRM_BIKE_URL"].presence : ENV["OSRM_FOOT_URL"].presence
        return per_profile.sub(%r{/+\z}, "") if per_profile

        profile.to_s == "bike" ? DEFAULT_BIKE_URL : DEFAULT_FOOT_URL
      end

      # v2: v1 cached the driving-only demo geometry under the same keys.
      def cache_key(profile, from_lat, from_lon, to_lat, to_lon)
        [
          "street_path/osrm/v2",
          profile,
          from_lat.round(5),
          from_lon.round(5),
          to_lat.round(5),
          to_lon.round(5)
        ]
      end

      def usable_point?(lat, lon)
        lat.between?(-90, 90) && lon.between?(-180, 180)
      end

      def fetch_osrm(profile, from_lat, from_lon, to_lat, to_lon)
        coords = "#{from_lon},#{from_lat};#{to_lon},#{to_lat}"
        url_profile = profile.to_s == "car" ? "driving" : profile
        uri = URI("#{base_url(profile)}/route/v1/#{url_profile}/#{coords}")
        uri.query = URI.encode_www_form(
          overview: "full",
          geometries: "geojson",
          steps: (profile.to_s == "car" ? "false" : "true"),
          alternatives: "false"
        )
        response = Transit::KeepAliveHttp.get(uri, open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT)
        raise Timeout::Error, "osrm http #{response.code}" unless response.is_a?(Net::HTTPSuccess)

        parse_osrm_payload(JSON.parse(response.body), profile)
      end

      # Visible for tests: raises JSON::ParserError (a StaleCache failure)
      # when the server answered with a driving route for a foot/bike ask.
      def parse_osrm_payload(payload, profile)
        raise JSON::ParserError, "osrm #{payload['code']}" unless payload["code"] == "Ok"

        route = Array(payload["routes"]).first
        raise JSON::ParserError, "osrm empty route" unless route

        coordinates = route.dig("geometry", "coordinates")
        raise JSON::ParserError, "osrm empty geometry" unless coordinates.is_a?(Array) && coordinates.length >= 2

        steps = Array(route["legs"]).flat_map { |leg| Array(leg["steps"]) }
        modes = steps.filter_map { |step| step["mode"].presence }.uniq
        expected = EXPECTED_MODES[profile.to_s]
        if expected && modes.any? && modes != [ expected ]
          raise JSON::ParserError, "osrm #{profile} returned #{modes.join(',')} (car-only server)"
        end

        {
          "geometry" => thin(coordinates.map { |lon, lat| [ lat.to_f, lon.to_f ] }),
          "meters" => route["distance"].to_f,
          "seconds" => route["duration"].to_f,
          "profile" => profile.to_s,
          "street_names" => steps.filter_map { |step| step["name"].presence }.uniq
        }
      end

      def thin(points)
        return points if points.length <= MAX_POINTS

        step = (points.length / MAX_POINTS.to_f).ceil
        points.each_with_index.filter_map do |point, index|
          point if (index % step).zero? || index == points.length - 1
        end
      end
    end
  end
end
