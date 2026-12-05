# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module Transit
  module Itinerary
    # A school is a large campus: its centroid is somewhere inside, and a
    # route that ends there is meaningless. Origins / destinations that are
    # schools are therefore moved to one of the campus gates — the main gate
    # (大門) or a side gate (側門), whichever is on the way to the other end —
    # using the entrance / gate nodes OpenStreetMap has around the campus.
    #
    # Lookups go through Overpass (configurable with OVERPASS_URL, mirrors are
    # tried in turn) and are cached for weeks; a failed lookup never blocks
    # planning, the place just stays where it was.
    module SchoolGate
      SCHOOL_TYPES = %w[school university college kindergarten primary_school secondary_school].freeze
      SCHOOL_NAME = /(大學|學院|學校|國小|國中|高中|高職|高工|高商|中學|小學|女中|附中|附小|附幼|實小|實中|幼兒園|幼稚園|國民小學|國民中學|校區|分校|university|college|school)\z/i
      AMENITIES = "school|university|college|kindergarten"
      OVERPASS_URLS = %w[
        https://maps.mail.ru/osm/tools/overpass/api/interpreter
        https://overpass-api.de/api/interpreter
        https://overpass.kumi.systems/api/interpreter
      ].freeze
      SEARCH_RADIUS_METERS = 600
      # A main gate wins over a nearer side gate unless the side gate saves
      # more than this walk.
      MAIN_GATE_SLACK_METERS = 400
      CACHE_TTL = 30.days
      STALE_TTL = 90.days
      OPEN_TIMEOUT = 3
      # Overpass can take 10+ s on a big campus. The lookup runs in the
      # background (started as soon as a school shows up in a place search);
      # planning waits at most PLAN_WAIT for it and otherwise goes ahead.
      READ_TIMEOUT = 25
      PLAN_WAIT = 6
      USER_AGENT = "public-transportation-map/1.0 (school gates; server-side)"
      MAIN_NAME = /大門|校門|正門|主入口|main gate/i
      SIDE_NAME = /側門|後門|[東西南北]門|小門/
      EXCLUDED_NAME = /宿舍|停車|車庫|貨|員工|教職|垃圾|消防|工務|警衛/
      EXCLUDED_ENTRANCE = %w[emergency service staff delivery private].freeze

      INFLIGHT = {}
      INFLIGHT_LOCK = Mutex.new

      class << self
        # Tests inject ->(place) { [gate_node, ...] } (Overpass elements).
        attr_accessor :fetcher
      end

      module_function

      def enabled?
        return false if ENV["SCHOOL_GATES_ENABLED"] == "0"
        return false if Rails.env.test? && ENV["SCHOOL_GATES_ENABLED"] != "1" && fetcher.nil?

        true
      end

      # Moves each school end to its gate, facing the other end.
      def snap_pair(origin, destination)
        [ snap(origin, toward: destination), snap(destination, toward: origin) ]
      end

      def school?(place)
        return false unless place.is_a?(Hash)

        types = Array(place["types"]).map(&:to_s)
        return true if types.intersect?(SCHOOL_TYPES)

        name = place["name"].to_s.sub(/[（(].*[）)]\z/, "").strip
        name.match?(SCHOOL_NAME)
      end

      def snap(place, toward: nil)
        return place unless enabled? && school?(place)
        return place if place["gate"]

        gates = gates_for(place)
        return place if gates.blank?

        gate = choose(gates, toward)
        return place unless gate

        place.merge(
          "name" => "#{place['name']}（#{gate['label']}）",
          "lat" => gate["lat"],
          "lon" => gate["lon"],
          "gate" => gate.slice("label", "kind", "lat", "lon"),
          "campus" => { "name" => place["name"], "lat" => place["lat"], "lon" => place["lon"] }
        )
      rescue StandardError => e
        Rails.logger.warn("[SchoolGate] #{e.class}: #{e.message.to_s.truncate(160)}")
        place
      end

      # Gate candidates, best first: main gates, then side entrances, then
      # bare gate nodes (only when nothing better exists). Empty when the
      # lookup is still running or failed — the place then stays put.
      def gates_for(place, wait: PLAN_WAIT)
        return classify(Array(fetcher.call(place))) if fetcher

        key = ActiveSupport::Cache.expand_cache_key(cache_key(place))
        cached = Rails.cache.read(key)
        return classify(cached) unless cached.nil?

        thread = start_lookup(place, key)
        thread.join(wait)
        classify(Rails.cache.read(key))
      end

      # Fire-and-forget: warm the cache so the plan request finds the gates.
      def prefetch(place)
        return unless enabled? && school?(place) && fetcher.nil?

        key = ActiveSupport::Cache.expand_cache_key(cache_key(place))
        return unless Rails.cache.read(key).nil?

        start_lookup(place, key)
        nil
      rescue StandardError
        nil
      end

      def start_lookup(place, key)
        INFLIGHT_LOCK.synchronize do
          INFLIGHT[key] ||= Thread.new do
            Transit::StaleCache.fetch(cache_key(place), expires_in: CACHE_TTL, stale_for: STALE_TTL) do
              fetch_elements(place)
            end
          rescue StandardError => e
            Rails.logger.warn("[SchoolGate] #{e.class}: #{e.message.to_s.truncate(160)}")
          ensure
            INFLIGHT_LOCK.synchronize { INFLIGHT.delete(key) }
          end
        end
      end

      def cache_key(place)
        id = place["place_id"].to_s
        if id.start_with?("osm:")
          [ "school_gate/v1", id ]
        else
          [ "school_gate/v1", BusStopSearch.normalize(place["name"]), place["lat"].to_f.round(3), place["lon"].to_f.round(3) ]
        end
      end

      def classify(elements)
        nodes = Array(elements).filter_map do |element|
          next unless element["lat"] && element["lon"]

          tags = element["tags"] || {}
          next if excluded?(tags)

          kind = gate_kind(tags)
          next unless kind

          {
            "lat" => element["lat"].to_f,
            "lon" => element["lon"].to_f,
            "kind" => kind,
            "label" => gate_label(kind, tags),
            "generic" => !(tags["name"].to_s.include?("門") && tags["name"].to_s.length <= 10) && kind != "main"
          }
        end
        walkable = nodes.reject { |node| node["kind"] == "bare" }
        picked = walkable.presence || nodes
        # With no gate tagged as the main one we cannot tell front from side:
        # call untitled entrances plain 校門 rather than guess 側門.
        unless picked.any? { |node| node["kind"] == "main" }
          picked.each { |node| node["label"] = "校門" if node.delete("generic") }
        end
        picked.each { |node| node.delete("generic") }
        picked
      end

      def excluded?(tags)
        return true if tags["barrier"].to_s == "lift_gate"
        return true if %w[private no].include?(tags["access"].to_s)
        return true if tags["foot"].to_s == "no"
        return true if EXCLUDED_ENTRANCE.include?(tags["entrance"].to_s)
        return true if tags["name"].to_s.match?(EXCLUDED_NAME) && !tags["name"].to_s.match?(MAIN_NAME)

        false
      end

      def gate_kind(tags)
        name = [ tags["name"], tags["name:zh"], tags["name:en"] ].compact.join(" ")
        return "main" if tags["entrance"].to_s == "main" || name.match?(MAIN_NAME)
        return "side" if name.match?(SIDE_NAME) || tags["entrance"].present? || tags["barrier"].to_s == "entrance"
        return "bare" if tags["barrier"].to_s == "gate"

        nil
      end

      def gate_label(kind, tags)
        name = tags["name"].to_s.strip
        return name if name.length <= 10 && name.include?("門") && name.present?

        kind == "main" ? "大門" : "側門"
      end

      def choose(gates, toward)
        return gates.first if toward.nil? || toward["lat"].nil? || toward["lon"].nil?

        distance = lambda do |gate|
          Geometry.meters(gate["lat"], gate["lon"], toward["lat"].to_f, toward["lon"].to_f)
        end
        nearest = gates.min_by(&distance)
        mains = gates.select { |gate| gate["kind"] == "main" }
        main = mains.min_by(&distance)
        return nearest unless main
        return main if distance.call(main) <= distance.call(nearest) + MAIN_GATE_SLACK_METERS

        nearest
      end

      # ---- Overpass -------------------------------------------------------
      def fetch_elements(place)
        payload = overpass(query_for(place))
        elements = payload["elements"]
        raise JSON::ParserError, "overpass without elements" unless elements.is_a?(Array)

        elements
      end

      # Gates are vertices of the campus outline, so only the outline's nodes
      # are scanned (an `around` search over a whole campus polygon is 10x slower).
      def query_for(place)
        <<~QL
          [out:json][timeout:25];
          #{campus_ways(place)}
          (
            node(w.w)["barrier"~"^(gate|entrance)$"];
            node(w.w)["entrance"];
          );
          out body;
        QL
      end

      # Leaves the campus outline ways in the set `.w`.
      def campus_ways(place)
        if (match = place["place_id"].to_s.match(/\Aosm:(way|relation):(\d+)\z/))
          return "way(#{match[2]})->.w;" if match[1] == "way"

          return "rel(#{match[2]});way(r)->.w;"
        end

        name = place["name"].to_s.sub(/[（(].*[）)]\z/, "").strip
        around = "(around:#{SEARCH_RADIUS_METERS},#{place['lat'].to_f},#{place['lon'].to_f})"
        filter = "[\"amenity\"~\"^(#{AMENITIES})$\"][\"name\"=\"#{name.gsub(/["\\]/) { |char| "\\#{char}" }}\"]"
        "way#{around}#{filter}->.a;rel#{around}#{filter}->.r;way(r.r)->.rw;(.a;.rw;)->.w;"
      end

      def overpass(query)
        last_error = nil
        endpoints.each do |url|
          uri = URI(url)
          response = Net::HTTP.start(
            uri.host, uri.port,
            use_ssl: uri.scheme == "https", open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT
          ) do |http|
            request = Net::HTTP::Post.new(uri)
            request["User-Agent"] = USER_AGENT
            request.set_form_data("data" => query)
            http.request(request)
          end
          next last_error = "http #{response.code}" unless response.is_a?(Net::HTTPSuccess)

          return JSON.parse(response.body)
        rescue JSON::ParserError, SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError => e
          last_error = e.class.name
        end
        raise Timeout::Error, "overpass unavailable (#{last_error})"
      end

      def endpoints
        [ ENV["OVERPASS_URL"].presence, *OVERPASS_URLS ].compact.uniq
      end
    end
  end
end
