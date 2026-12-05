# frozen_string_literal: true

module Transit
  module Itinerary
    class PlaceResolver
      # Modes that share short city names (台中 / 臺中, 桃園, 新竹…) need the
      # system in the visible label — 台 vs 臺 is too easy to miss.
      LABELED_KINDS = %w[rail hsr metro ferry flight].freeze
      LOCATION_KINDS = %w[bus place address].freeze
      BUS_MATCH_METERS = 120.0
      PLACE_DUPLICATE_METERS = 40.0
      # Leave room for Google landmarks (schools, shops) beside transit poles.
      PLACE_SLOTS = 4

      class << self
        # geocoder: single-arg lookup stub (plan fallback). place_searcher: Google
        # autocomplete (limit:). osm_place_searcher: OSM non-stop places
        # (limit:) used without a Google key or when Google finds nothing.
        # maps_configured: override GoogleMaps.configured?.
        attr_accessor :geocoder, :place_searcher, :osm_place_searcher, :maps_configured, :reverse_admin

        def call(input, graph: Graph.current)
          raw = input.respond_to?(:to_h) ? input.to_h.symbolize_keys : {}
          lat = raw[:lat]
          lon = raw[:lon]
          if lat.present? && lon.present?
            name = raw[:name].presence || raw[:query].presence || I18n.t("map.itinerary.map_point")
            place = { "name" => name, "lat" => lat.to_f, "lon" => lon.to_f }
            place["place_id"] = raw[:place_id].to_s if raw[:place_id].present?
            place["types"] = Array(raw[:types]).map(&:to_s) if raw[:types].present?
            return place
          end

          query = raw[:query].to_s.strip
          return nil if query.blank?

          found = search(query, graph:, limit: 1).first
          return resolved(found) if found

          geocode(query)
        end

        # Itinerary legs read `name`; prefer the mode-tagged label so 台中／臺中
        # stay distinguishable after the rider confirms a suggestion.
        def resolved(place)
          return place if place.blank?

          place.merge("name" => place["label"].presence || place["name"])
        end

        # scope: :all (default) merges everything, landmarks first; :local is
        # the fast graph + bus-pole lookup only; :landmarks is only the
        # network-backed non-stop places. The UI asks for :local and
        # :landmarks in parallel so the dropdown opens without waiting on
        # Google / OSM, then drops the landmarks in at the top.
        def search(query, graph: Graph.current, limit: 8, scope: :all)
          scope = scope.to_s.presence_in(%w[all local landmarks]) || "all"
          # The landmark lookup is network-bound: start it before the local
          # (CPU-bound) search so the two overlap.
          pending = Thread.new { fetch_landmark_hits(query) } unless scope == "local"
          bus_hits = BusStopSearch.new(query:).call
          transit = transit_places(query, graph:, bus_hits:)
          landmarks = pending ? landmark_places(query, transit, hits: pending.value) : []

          merged = case scope
          when "local" then transit.first(limit)
          when "landmarks" then landmarks.first(limit)
          else
            # Landmarks lead; transit fills the remaining slots.
            landmarks = landmarks.first([ PLACE_SLOTS, limit - 1 ].min)
            landmarks + transit.first(limit - landmarks.size)
          end

          merged.each { |place| attach_admin!(place) }
          # Campus gate lookups are slow; start them while the rider is still
          # choosing so the plan request finds them cached.
          merged.each { |place| SchoolGate.prefetch(place) if place["kind"].to_s == "place" }
          merged.map { |place| decorate(place) }
        end

        def decorate(place)
          kind = place["kind"].to_s
          kind_label = kind_label_for(kind)
          location = place["admin"].presence || place["city"].presence
          if kind_label && LABELED_KINDS.include?(kind)
            place["label"] = "#{place["name"]}（#{kind_label}）"
            place["detail"] = [ kind_label, location.presence || place["detail"] ].compact_blank.join(" · ")
          elsif LOCATION_KINDS.include?(kind) && kind_label
            place["detail"] = location.present? ? "#{kind_label}，#{location}" : kind_label
          elsif kind_label && place["detail"].blank?
            place["detail"] = kind_label
          end
          place
        end

        def kind_label_for(kind)
          return if kind.blank?

          I18n.t("map.itinerary.kinds.#{kind}", default: nil)
        end

        def geocode(query)
          found = landmark_places(query, []).first
          return decorate(found) if found

          lookup = geocoder || Geocoder.method(:lookup)
          hit = lookup.call(query)
          return nil if hit.nil?

          decorate(
            "name" => hit["name"].presence || query,
            "lat" => hit["lat"].to_f,
            "lon" => hit["lon"].to_f,
            "kind" => hit["kind"].presence || "address",
            "admin" => hit["admin"]
          )
        rescue StandardError
          nil
        end

        def maps_ready?
          return maps_configured unless maps_configured.nil?

          GoogleMaps.configured?
        end

        private

        def transit_places(query, graph:, bus_hits:)
          places = []
          seen = {}
          append = lambda do |place|
            key = [ place["lat"].to_f.round(4), place["lon"].to_f.round(4), Geometry.normalize(place["name"]), place["kind"].to_s ]
            return if seen[key]

            seen[key] = true
            places << place
          end

          # Pull extra graph hits so a shared name like 西門 still keeps metro
          # ahead of out-of-town bus poles after dedupe.
          graph.search_stops(query, limit: 12).each do |place|
            enrich_bus_place!(place, bus_hits) if place["kind"].to_s == "bus"
            append.call(place)
          end
          bus_hits.each do |stop|
            append.call(
              "name" => stop["name"],
              "name_en" => stop["name_en"],
              "lat" => stop["lat"],
              "lon" => stop["lon"],
              "kind" => "bus",
              "city" => stop["city"],
              "place" => stop["place"]
            )
          end
          places
        end

        # Non-stop places for navigation: Google landmarks when a Maps key
        # is configured, otherwise OSM (Photon/Nominatim) places — and OSM
        # again as a fallback when Google returns nothing for the query.
        def landmark_places(query, transit, hits: nil)
          hits ||= fetch_landmark_hits(query)
          Array(hits).filter_map { |hit| serialize_landmark(hit, transit) }
        rescue StandardError
          []
        end

        # Raw provider hits: Google with a Maps key, otherwise OSM; OSM is also
        # the fallback when Google finds nothing.
        def fetch_landmark_hits(query)
          return [] unless BusStopSearch.ready?(BusStopSearch.normalize(query))

          hits = Array(primary_landmark_hits(query))
          return hits if hits.any? || !maps_ready?

          Array(osm_landmark_hits(query))
        rescue StandardError
          []
        end

        def primary_landmark_hits(query)
          if maps_ready?
            Array((place_searcher || Geocoder.method(:search)).call(query, limit: PLACE_SLOTS))
          else
            osm_landmark_hits(query)
          end
        end

        def osm_landmark_hits(query)
          searcher = effective_osm_searcher
          return [] unless searcher

          Array(searcher.call(query, limit: PLACE_SLOTS))
        end

        # Real OSM search only outside tests; tests inject osm_place_searcher.
        def effective_osm_searcher
          return osm_place_searcher if osm_place_searcher
          return nil if Rails.env.test?

          OsmPlaceSearch.method(:search)
        end

        def serialize_landmark(hit, transit)
          lat = hit["lat"].to_f
          lon = hit["lon"].to_f
          name = hit["name"].to_s.presence
          return if name.blank?
          return if landmark_duplicates_transit?(transit, name, lat, lon)

          {
            "name" => name,
            "label" => name,
            "lat" => lat,
            "lon" => lon,
            "kind" => "place",
            "admin" => hit["admin"].presence,
            "city" => hit["admin"].presence,
            "place_id" => hit["place_id"].presence,
            "types" => Array(hit["types"]).presence
          }.compact
        end

        def landmark_duplicates_transit?(transit, name, lat, lon)
          needle = Geometry.normalize(name)
          transit.any? do |stop|
            next false unless Geometry.meters(lat, lon, stop["lat"].to_f, stop["lon"].to_f) <= PLACE_DUPLICATE_METERS

            stop_name = Geometry.normalize(stop["name"])
            label = Geometry.normalize(stop["label"].to_s)
            stop_name.include?(needle) || needle.include?(stop_name) ||
              (label.present? && (label.include?(needle) || needle.include?(label)))
          end
        end

        def enrich_bus_place!(place, bus_hits)
          return if place["city"].present?

          match = nearest_bus_hit(place, bus_hits)
          return unless match

          place["city"] = match["city"] if match["city"].present?
          place["place"] = match["place"] if match["place"].present?
        end

        def nearest_bus_hit(place, bus_hits)
          lat = place["lat"].to_f
          lon = place["lon"].to_f
          name = Geometry.normalize(place["name"])
          candidates = bus_hits.select do |stop|
            Geometry.normalize(stop["name"]) == name ||
              Geometry.normalize(stop["label"].to_s) == name
          end
          match = candidates.min_by { |stop| Geometry.meters(lat, lon, stop["lat"].to_f, stop["lon"].to_f) }
          return unless match
          return if Geometry.meters(lat, lon, match["lat"].to_f, match["lon"].to_f) > BUS_MATCH_METERS

          match
        end

        def attach_admin!(place)
          return unless place["kind"].to_s == "bus"
          return if place["admin"].present?

          admin = reverse_admin_for(place["lat"], place["lon"])
          place["admin"] = admin if admin.present?
          place["admin"] ||= place["city"]
          warm_reverse_admin(place["lat"], place["lon"]) if place["admin"] == place["city"]
        end

        def reverse_admin_for(lat, lon)
          if reverse_admin
            return reverse_admin.call(lat, lon)
          end

          Geocoder.reverse_cached(lat, lon)&.dig("admin")
        rescue StandardError
          nil
        end

        def warm_reverse_admin(lat, lon)
          return if reverse_admin
          return if lat.blank? || lon.blank?
          return unless GoogleMaps.api_key.present?

          Thread.new do
            Geocoder.reverse(lat, lon)
          rescue StandardError
            nil
          end
        end
      end
    end
  end
end
