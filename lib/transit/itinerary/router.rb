# frozen_string_literal: true

module Transit
  module Itinerary
    # Round-based public transit search (RAPTOR) over a compiled Graph.
    class Router
      MAX_ROUNDS = 5
      WINDOW = 180
      DAY_HORIZON = 18 * 60
      DEPARTURE_CAP = 40
      MIN_TRANSFER = 2
      WALK_ONLY_METERS = 1_200
      RESULT_CAP = 6
      # More choices: after the profile searches, hide the routes the best
      # trips rely on one at a time and plan again. Bounded so the extra
      # searches stay cheap (each is pruned to near the best arrival).
      VARIATION_SEARCHES = 4
      # Extra alternatives are a bonus: stop starting new full searches once
      # they have used this long, and answer with what we have.
      ALT_BUDGET_SECONDS = 4.0
      VARIATION_CUMULATIVE = 2
      VARIATION_SLACK_MINUTES = 45
      # Beyond this, city buses are only used for first/last mile near O/D.
      LONG_HAUL_METERS = 25_000
      LOCAL_BUS_METERS = 3_000
      CORRIDOR_PAD_METERS = 40_000
      # Island ferry/airport terminals may sit outside the O–D bbox (高雄港 for
      # 台北→馬公); pull them in and allow city buses that feed those gateways.
      ISLAND_GATEWAY_PAD_DEG = 0.18
      ISLAND_NAME_HINTS = %w[
        澎湖 馬公 綠島 蘭嶼 小琉球 金門 馬祖 南竿 北竿 七美 望安
        琉球 福澳 尚義 penghu magong kinmen matsu nangan liuqiu
      ].freeze
      # After the first profile finds a trip, later searches ignore arrivals
      # much worse than that (still leave room for fewer-transfer options).
      PRUNE_SLACK_MINUTES = 75
      PROFILES = [
        { "id" => "earliest", transfer_penalty: 0, walk_weight: 1 },
        { "id" => "fewer_transfers", transfer_penalty: 45, walk_weight: 1 },
        { "id" => "less_walking", transfer_penalty: 0, walk_weight: 4 }
      ].freeze

      # Modes a rider can opt in or out of. Walking is always available.
      MODES = %w[metro rail hsr bus ferry flight bike].freeze
      # Street (sidewalk / bike lane) geometry is cosmetic: wait at most this
      # long, and let slower lookups finish in the background so the next
      # identical request finds them cached.
      STREET_PATH_BUDGET = 1.2
      # A taxi hop's road line is the point of the option, and long drives
      # take the routing server a little longer.
      CAR_PATH_BUDGET = 3.5
      # Transfers longer than this (as the crow flies) are shuttle hops, not walks.
      SHUTTLE_TRANSFER_METERS = 2_500
      # Last resorts so a plan is never empty: first look further for stops
      # (and drop the long-haul bus restrictions), then walk a few km, then
      # offer a taxi / shuttle hop.
      WIDE_ACCESS_STEPS = [ [ 6_000, 40 ], [ 15_000, 40 ], [ 40_000, 200 ] ].freeze
      HIKE_MAX_METERS = 15_000
      LOOKAHEAD_DAYS = 7
      LOOKAHEAD_RADIUS_METERS = 40_000
      LOOKAHEAD_BUDGET_SECONDS = 25
      RELAX_BUDGET_SECONDS = 20
      MORNING_START_MINUTES = 6 * 60
      # A peak or trail end can only be reached on foot: a taxi stops at the
      # trailhead. Hiking pace is 3 km/h, and the straight line understates a
      # mountain path.
      HIKE_METERS_PER_MIN = 50.0
      HIKE_TERRAIN_FACTOR = 1.5
      MOUNTAIN_TYPES = %w[peak volcano ridge saddle cliff rock hill mountain_pass].freeze
      MOUNTAIN_NAME = /(山|峰|嶺|岳|尖|頂|埡口)\z|主峰|[東西南北]峰/
      WALK_FALLBACK_METERS = 3_000
      TAXI_METERS_PER_MIN = 500.0
      TAXI_HIGHWAY_METERS_PER_MIN = 800.0
      TAXI_HIGHWAY_FROM_METERS = 10_000
      TAXI_MAX_METERS = 250_000
      TAXI_WAIT_MINUTES = 5
      RELAXED_PAD_RANGE = (40_000..120_000)

      attr_reader :notice

      # Accepts a list / comma string of MODES. Blank or all modes = no filter.
      def self.normalize_modes(raw)
        list = raw.is_a?(String) ? raw.split(",") : Array(raw)
        list = list.map { |mode| mode.to_s.strip.downcase }.select { |mode| MODES.include?(mode) }.uniq
        return nil if list.empty? || list.size == MODES.size

        list
      end

      # fast: a quick first answer — the best transit connections only, with
      # no alternative routes, bike plan or street-following geometry. The
      # full search follows and replaces it.
      # allow_taxi: opt-in shuttle / taxi hops (default off so plans stay transit).
      def initialize(graph, origin:, destination:, depart_at:, modes: nil, fast: false, allow_taxi: false)
        @graph = graph
        @fast = fast
        @allow_taxi = ActiveModel::Type::Boolean.new.cast(allow_taxi)
        @allowed_modes = (list = self.class.normalize_modes(modes)) && list.to_set
        @service_cache = {}
        @origin = origin
        @destination = destination
        @depart_at = depart_at
        @date = depart_at.to_date
        @depart_min = depart_at.hour * 60 + depart_at.min
        @latest = @depart_min + WINDOW
        @notice = nil
        @blocked_routes = nil
        @prune_clock = nil
        @access_meters = Geometry::ACCESS_METERS
        @access_limit = 16
        prepare_pruning!
        @initial_latest = @latest
        @initial_prune_clock = @prune_clock
      end

      def call
        return [] unless @origin && @destination

        reset_search_state! if @rescheduled
        # The bike plan waits on the YouBike feed and a road lookup (network):
        # let it run while the transit search burns CPU.
        bike_future = start_bike_plan unless @fast

        @egress_stops = stops_around(@destination, @access_meters, @access_limit)
        merge_island_water_air_access!
        found = collect_itineraries
        if found.none? { |item| item["profile"] != "walk" }
          @latest = @depart_min + DAY_HORIZON
          @prune_clock = nil
          later = collect_itineraries
          if later.any? { |item| item["profile"] != "walk" }
            later.each { |item| item["later"] = true unless item["profile"] == "walk" }
            @notice = I18n.t("map.itinerary.later_notice")
            found = later
          end
        end
        found = relaxed_search(found) if found.none? { |item| item["profile"] != "walk" }
        found = later_days_search(found) if found.none? { |item| item["profile"] != "walk" }
        @alt_deadline = monotonic_now + ALT_BUDGET_SECONDS
        unless @fast
          found = diversify_trunk_modes(found)
          found = diversify(found) if found.count { |item| item["profile"] != "walk" } < 2
          found = vary_routes(found)
        end
        bike = bike_future&.value
        found << bike if bike && found.none? { |item| item["duration_minutes"].to_i <= bike["duration_minutes"] }
        walk = direct_walk
        if walk && (found.empty? || walk["duration_minutes"] < found.first["duration_minutes"])
          found << walk unless found.any? { |item| item["signature"] == walk["signature"] }
        end
        # When only long connections exist, a taxi / shuttle hop is a fair
        # alternative to show next to them.
        if found.empty? || @relaxed
          fallback = last_resort_itinerary
          if fallback && (found.empty? || (fallback["profile"] == "shuttle" && !mountain_place?(@origin) && !mountain_place?(@destination) &&
              fallback["duration_minutes"] < found.map { |item| item["duration_minutes"].to_i }.min))
            found << fallback
          end
        end
        # Diversify may append a faster ferry/flight after an earlier profile hit.
        found.sort_by! { |item|
          [ item["profile"] == "walk" ? 1 : 0, item["duration_minutes"].to_i, item["transfers"].to_i ]
        }
        results = found.first(RESULT_CAP).map { |item| item.except("signature") }
        if @fast && results.any?
          annotate_motion_sickness!(results)
          return results
        end

        decorate_street_paths!(results)
        before = results.size
        results = reconcile_shuttle_times(results)
        if results.size < before && @shuttle_ratio && !@rescheduled
          # The road took longer than the estimate, so a planned connection
          # was missed: plan again with a slower shuttle.
          @rescheduled = true
          @taxi_scale = @shuttle_ratio.clamp(1.2, 3.0)
          return call
        end
        if results.empty? && (fallback = last_resort_itinerary)
          results = [ fallback.except("signature") ]
          decorate_street_paths!(results)
        end
        @notice = I18n.t("map.itinerary.no_data_notice") if results.empty? && @notice.nil?
        annotate_motion_sickness!(results)
        results
      end

      # Winding road stretches on bus / taxi legs, so the rider can be warned
      # (and pick another option, or take medication, before boarding).
      def annotate_motion_sickness!(itineraries)
        Array(itineraries).each do |itinerary|
          total = 0.0
          Array(itinerary["legs"]).each do |leg|
            next unless (leg["kind"] == "ride" && leg["mode"] == "bus") || leg["shuttle"]

            stretches = CurvyRoad.stretches(leg["geometry"])
            next if stretches.empty?

            km = stretches.sum { |stretch| stretch["km"] }.round(1)
            leg["motion_sickness"] = { "km" => km, "stretches" => stretches }
            total += km
          end
          itinerary["motion_sickness_km"] = total.round(1) if total.positive?
        end
        itineraries
      end

      # Harbor ↔ airport on the same island is often 2–8 km; treat those
      # terminals as access/egress with the real walk (or last-mile) time.
      def merge_island_water_air_access!
        return if @gateway_ids.blank?

        existing_egress = @egress_stops.map(&:first).to_set
        @gateway_ids.each do |sid|
          stop = @graph.stops[sid]
          next unless %w[ferry flight].include?(stop["kind"].to_s)

          if near_place?(stop, @destination, 15_000) && !existing_egress.include?(sid)
            dist = Geometry.meters(stop["lat"], stop["lon"], @destination["lat"], @destination["lon"])
            # An airport or harbour 10 km from a peak is no trailhead.
            next if dist > SHUTTLE_TRANSFER_METERS && mountain_place?(@destination)

            @egress_stops << [ sid, dist ]
            existing_egress << sid
          end
        end
      end

      private

      def prepare_pruning!
        return if @graph.nil? || @origin.nil? || @destination.nil?

        @od_meters = Geometry.meters(@origin["lat"], @origin["lon"], @destination["lat"], @destination["lon"])
        @restrict_local_bus = @od_meters > LONG_HAUL_METERS
        pad_meters = [ [ @od_meters * 0.55 + 8_000, CORRIDOR_PAD_METERS ].min, 12_000 ].max
        mid_lat = (@origin["lat"].to_f + @destination["lat"].to_f) / 2.0
        lat_pad = pad_meters / 111_320.0
        lon_pad = pad_meters / (111_320.0 * Math.cos(mid_lat * Math::PI / 180).abs.clamp(0.2, 1.0))
        @min_lat = [ @origin["lat"].to_f, @destination["lat"].to_f ].min - lat_pad
        @max_lat = [ @origin["lat"].to_f, @destination["lat"].to_f ].max + lat_pad
        @min_lon = [ @origin["lon"].to_f, @destination["lon"].to_f ].min - lon_pad
        @max_lon = [ @origin["lon"].to_f, @destination["lon"].to_f ].max + lon_pad
        @gateway_ids = Set.new
        prepare_island_gateways!

        return unless @restrict_local_bus

        @access_ids = @graph.stops_near(@origin["lat"], @origin["lon"], LOCAL_BUS_METERS, limit: 80).map(&:first).to_set
        @egress_ids = @graph.stops_near(@destination["lat"], @destination["lon"], LOCAL_BUS_METERS, limit: 80).map(&:first).to_set
        @local_bus_ok = {}
      end

      def prepare_island_gateways!
        water_air = []
        @graph.stops.each_with_index do |stop, id|
          next unless %w[ferry flight].include?(stop["kind"].to_s)

          water_air << id
        end
        return if water_air.empty?

        seed = water_air.select { |id| water_air_seed_terminal?(@graph.stops[id]) }
        return if seed.empty?

        terminals = Set.new(seed)
        @graph.patterns.each do |pattern|
          route = @graph.route_at(pattern)
          next unless %w[ferry flight].include?(route["mode"].to_s)

          stops = pattern["stops"]
          next unless stops.any? { |sid| terminals.include?(sid) }

          stops.each { |sid| terminals << sid }
        end

        terminals.each do |sid|
          stop = @graph.stops[sid]
          lat = stop["lat"].to_f
          lon = stop["lon"].to_f
          @min_lat = [ @min_lat, lat - ISLAND_GATEWAY_PAD_DEG ].min
          @max_lat = [ @max_lat, lat + ISLAND_GATEWAY_PAD_DEG ].max
          @min_lon = [ @min_lon, lon - ISLAND_GATEWAY_PAD_DEG ].min
          @max_lon = [ @max_lon, lon + ISLAND_GATEWAY_PAD_DEG ].max
          @gateway_ids << sid
          @graph.stops_near(lat, lon, LOCAL_BUS_METERS, limit: 48).each do |id, _dist|
            @gateway_ids << id
          end
        end
      end

      def water_air_seed_terminal?(stop)
        # Catch harbor + airport that share an island (馬公商港 ↔ 馬公機場 ~6 km).
        return true if near_place?(stop, @origin, 12_000) || near_place?(stop, @destination, 12_000)

        od_hints = island_hints_in(@origin["name"]) | island_hints_in(@destination["name"])
        return false if od_hints.empty?

        stop_hints = island_hints_in(stop["name"])
        od_hints.intersect?(stop_hints)
      end

      def near_place?(stop, place, meters = Geometry::ACCESS_METERS * 3)
        Geometry.meters(stop["lat"], stop["lon"], place["lat"], place["lon"]) <= meters
      end

      def island_hints_in(name)
        raw = Geometry.normalize(name.to_s)
        return Set.new if raw.blank?

        ISLAND_NAME_HINTS.select { |hint| raw.include?(Geometry.normalize(hint)) }.to_set
      end

      def island_name_hint?(name)
        island_hints_in(name).any?
      end

      def island_trip?
        return true if island_name_hint?(@origin&.dig("name")) || island_name_hint?(@destination&.dig("name"))

        # Any airport / harbor within 12 km counts as a gateway (松山機場 is
        # near 大安), but only a long trip actually crosses water to use one.
        @restrict_local_bus && @gateway_ids&.any?
      end

      def collect_itineraries
        found = []
        return found unless @graph && @graph.stops.any?

        profiles_for_search.each do |profile|
          itinerary = search(profile)
          next if itinerary.nil?
          next if found.any? { |item| item["signature"] == itinerary["signature"] }

          found << itinerary
          tighten_prune_clock!(itinerary)
        end
        found
      end

      def profiles_for_search
        # Long-haul less-walking rarely differs from earliest and costs a full RAPTOR.
        return PROFILES.reject { |profile| profile["id"] == "less_walking" } if @restrict_local_bus || @relaxing

        PROFILES
      end

      def tighten_prune_clock!(itinerary)
        return if itinerary.nil? || itinerary["profile"] == "walk"

        arrive = @depart_min + itinerary["duration_minutes"].to_i
        ceiling = arrive + PRUNE_SLACK_MINUTES
        @prune_clock = @prune_clock.nil? ? ceiling : [ @prune_clock, ceiling ].min
      end

      # When HSR/TRA wins, still surface highway coach (and TRA if only HSR).
      # Island O/D: always try to show both 渡輪 and 飛機 when both exist.
      def diversify_trunk_modes(found)
        return found if @graph.nil? || @graph.stops.empty? || found.length >= RESULT_CAP

        modes = trunk_modes_in(found)
        if island_trip?
          if mode_allowed?("ferry") && !modes.include?("ferry")
            append_alternate(found, blocked_modes: %w[flight], profile_id: "alternate") do |itinerary|
              trunk_modes_in([ itinerary ]).include?("ferry")
            end
          end
          if mode_allowed?("flight") && !trunk_modes_in(found).include?("flight")
            append_alternate(found, blocked_modes: %w[ferry], profile_id: "alternate") do |itinerary|
              trunk_modes_in([ itinerary ]).include?("flight")
            end
          end
        end

        modes = trunk_modes_in(found)
        return found unless (modes & %w[hsr rail]).any?
        # A highway coach / TRA alternative only makes sense between cities;
        # on a short trip these extra full searches (each over the 18h
        # horizon) cost ~1s for a result nobody would choose.
        return found unless @restrict_local_bus

        # Coach even when HSR is fastest — hide rail trunks so intercity bus can win.
        if mode_allowed?("bus") && !modes.include?("bus")
          append_alternate(found, blocked_modes: %w[hsr rail flight], profile_id: "coach") do |itinerary|
            trunk_modes_in([ itinerary ]).include?("bus")
          end
        end

        # TRA alternative when the only long-haul option was HSR.
        # A short TRA hop at the end of an HSR trip is not a TRA alternative.
        if mode_allowed?("rail") && trunk_modes_in(found).include?("hsr") && found.none? { |item| long_rail?(item) }
          # Coaches would win the earliest-arrival race, so rule them out too
          # when the first try does not end up on the rails.
          [ %w[hsr flight], %w[hsr flight bus] ].each do |blocked|
            append_alternate(found, blocked_modes: blocked, profile_id: "alternate") do |itinerary|
              long_rail?(itinerary)
            end
            break if found.any? { |item| long_rail?(item) }
          end
        end

        found
      end

      # When profiles collapse to one path, hide those routes and search once more.
      def diversify(found)
        return found if found.length >= RESULT_CAP || @graph.nil? || @graph.stops.empty?

        blocked = route_ids_in(found)
        return found if blocked.empty?

        append_alternate(found, blocked_routes: blocked, profile_id: "alternate")
        found
      end

      # More choices after the profile searches, in two passes:
      # 1. hide every route offered so far → a trip on routes not yet shown;
      # 2. hide one route at a time (longest ride first) → the same corridor
      #    with a different line, bus or transfer.
      # Each pass is pruned to near the best arrival and the total number of
      # searches is bounded, so this adds a fraction of a second at most.
      def vary_routes(found)
        transit = found.reject { |item| %w[walk bike].include?(item["profile"]) }
        return found if transit.empty? || found.length >= RESULT_CAP
        return found if found.any? { |item| item["later"] }

        best = transit.map { |item| item["duration_minutes"].to_i }.min
        ceiling = best + [ VARIATION_SLACK_MINUTES, best ].max
        limit = @depart_min + ceiling
        searches = 0

        while searches < VARIATION_CUMULATIVE && found.length < RESULT_CAP && !alt_expired?
          searches += 1
          itinerary = search_without_routes(route_ids_in(found).to_a, arrival_ceiling: limit)
          break unless acceptable_variation?(itinerary, found, ceiling)

          found << itinerary
        end

        queue = ride_route_ids_by_length(transit)
        tried = Set.new
        while searches < VARIATION_SEARCHES && found.length < RESULT_CAP && queue.any? && !alt_expired?
          route_id = queue.shift
          next unless tried.add?(route_id)

          searches += 1
          itinerary = search_without_routes([ route_id ], arrival_ceiling: limit)
          next unless acceptable_variation?(itinerary, found, ceiling)

          found << itinerary
          queue.concat(ride_route_ids_by_length([ itinerary ]).reject { |id| tried.include?(id) })
        end
        found
      end

      def acceptable_variation?(itinerary, found, ceiling)
        return false if itinerary.nil?
        return false if found.any? { |item| item["signature"] == itinerary["signature"] }

        itinerary["duration_minutes"].to_i <= ceiling
      end

      def monotonic_now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def alt_expired?
        @alt_deadline && monotonic_now > @alt_deadline
      end

      # nil when bikes are not wanted; otherwise a thread whose value is the
      # bike itinerary (nil on any failure).
      def start_bike_plan
        return nil unless mode_allowed?("bike")

        Thread.new do
          Rails.application.executor.wrap { bike_itinerary }
        rescue StandardError
          nil
        end
      end

      def search_without_routes(route_ids, arrival_ceiling:)
        previous_prune = @prune_clock
        @prune_clock = arrival_ceiling
        @blocked_routes = Set.new(route_ids)
        search(PROFILES.first.merge("id" => "alternate"))
      ensure
        @blocked_routes = nil
        @prune_clock = previous_prune
      end

      def ride_route_ids_by_length(itineraries)
        minutes = Hash.new(0)
        Array(itineraries).each do |item|
          Array(item["legs"]).each do |leg|
            next unless leg["kind"] == "ride" && leg["mode"] != "bike"

            id = leg["route_id"].to_s
            minutes[id] += leg["minutes"].to_i if id.present?
          end
        end
        minutes.sort_by { |_id, total| -total }.map(&:first)
      end

      def append_alternate(found, profile_id:, blocked_modes: nil, blocked_routes: nil)
        return if found.length >= RESULT_CAP || alt_expired?

        with_relaxed_prune do
          @blocked_modes = blocked_modes && Set.new(blocked_modes)
          @blocked_routes = blocked_routes && Set.new(blocked_routes)
          itinerary = search(PROFILES.first.merge("id" => profile_id))
          next if itinerary.nil?
          next if found.any? { |item| item["signature"] == itinerary["signature"] }
          next if block_given? && !yield(itinerary)

          found << itinerary
        end
      ensure
        @blocked_modes = nil
        @blocked_routes = nil
      end

      # Nothing found with the normal limits. Look harder before giving up:
      # allow city buses all the way, widen the search area, and when an end
      # has no stop within walking distance, accept stops a few km away
      # (those hops show as 接駁 when taxi is allowed).
      def relaxed_search(found)
        return found unless @graph && @graph.stops.any?

        steps = access_widen_steps
        wide_first = no_stops_near?(@origin) || no_stops_near?(@destination)
        stages = wide_first ? steps + [ nil ] : [ nil ] + steps
        # A summit is never next to a stop: go straight to hiking range.
        if mountain_place?(@origin) || mountain_place?(@destination)
          hike_step = steps.find { |meters, _| meters >= 10_000 } || steps.last
          stages = [ hike_step ].compact + (stages - [ hike_step ])
        end
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + RELAX_BUDGET_SECONDS
        stages.each do |wide|
          break if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

          # A "route" that is only a taxi hop is the last resort's job.
          result = with_relaxed_limits(wide:) { collect_itineraries }
            .select { |item| Array(item["legs"]).any? { |leg| leg["kind"] == "ride" } }
          next if result.empty?

          @notice = I18n.t("map.itinerary.relaxed_notice")
          @relaxed = true
          return result
        end
        found
      end

      # Without taxi, only widen a little (still walkable). Peaks still get
      # hiking-range access. With taxi, accept multi-km first/last miles.
      def access_widen_steps
        return WIDE_ACCESS_STEPS if @allow_taxi

        steps = [ [ WALK_FALLBACK_METERS, 40 ] ]
        if mountain_place?(@origin) || mountain_place?(@destination)
          steps << [ HIKE_MAX_METERS, 40 ]
        end
        steps
      end

      # A first / last mile longer than anyone walks is a shuttle / taxi hop
      # (shown as 接駁): timed like one instead of at walking pace.
      def access_minutes(distance, place = nil)
        return Geometry.walk_minutes(distance) if distance <= SHUTTLE_TRANSFER_METERS
        return hike_minutes(distance) if distance <= HIKE_MAX_METERS && mountain_place?(place)
        return taxi_minutes(distance) if @allow_taxi

        Geometry.walk_minutes(distance)
      end

      def hike_minutes(distance)
        [ (distance * HIKE_TERRAIN_FACTOR / HIKE_METERS_PER_MIN).ceil, 1 ].max
      end

      # Peaks and the like (OSM type or name): the last stretch is a hike.
      def mountain_place?(place)
        return false unless place.is_a?(Hash)
        return false unless place["kind"].to_s.in?([ "", "place", "address" ])

        types = Array(place["types"]).map(&:to_s)
        return true if types.intersect?(MOUNTAIN_TYPES)

        place["name"].to_s.sub(/[（(].*[）)]\z/, "").strip.match?(MOUNTAIN_NAME)
      end

      def taxi_minutes(distance)
        speed = distance > TAXI_HIGHWAY_FROM_METERS ? TAXI_HIGHWAY_METERS_PER_MIN : TAXI_METERS_PER_MIN
        [ (distance * Geometry::RIDE_FACTOR * (@taxi_scale || 1.0) / speed).ceil + TAXI_WAIT_MINUTES, 1 ].max
      end

      # Island flights and boats may only run on some weekdays: look at the
      # next days for the same departure time before giving up.
      def later_days_search(found)
        return found unless @graph && @graph.stops.any?
        # No stop anywhere on the place's own island: more days cannot help.
        return found if [ @origin, @destination ].any? { |place| stops_around(place, LOOKAHEAD_RADIUS_METERS, 1).empty? }

        home = @date
        home_depart = @depart_min
        wide_needed = no_stops_near?(@origin) || no_stops_near?(@destination)
        @lookahead_deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + LOOKAHEAD_BUDGET_SECONDS
        # A morning start (then midnight) covers anything later that day, and a
        # Friday-only flight may leave before the rider's own hour.
        overnight = overnight_search(home, home_depart)
        return overnight if overnight

        # Cheap plain searches over every day first; the wide-access searches
        # only when none of them finds anything.
        [ false, true ].each do |wide|
          next if wide && !wide_needed

          [ [ home_depart, MORNING_START_MINUTES ].min, 0 ].uniq.each do |depart_min|
            @depart_min = depart_min
            LOOKAHEAD_DAYS.times do |index|
              return found_after_lookahead(home, home_depart, found) if lookahead_expired?

              @date = home + index + 1
              @service_cache = {}
              @latest = @depart_min + DAY_HORIZON
              @prune_clock = nil
              result = wide ? relaxed_candidates : collect_itineraries.select { |item| ride?(item) }
              next if result.empty?

              result.each { |item| item["later"] = true }
              clock = format("%02d:%02d", @depart_min / 60, @depart_min % 60)
              @notice = I18n.t("map.itinerary.later_day_notice", date: "#{@date.month}/#{@date.day} #{clock}")
              return result
            end
          end
        end
        found_after_lookahead(home, home_depart, found)
      end

      # Last try: a journey that has to wait for tomorrow's first services
      # (a peak behind a once-a-day bus, an island flight in the morning).
      def overnight_search(home, home_depart)
        @date = home
        @depart_min = home_depart
        @horizon_days = 2
        @service_cache = {}
        @prune_clock = nil
        @latest = @depart_min + DAY_HORIZON * @horizon_days
        result = collect_itineraries.select { |item| ride?(item) }
        result = relaxed_candidates if result.empty?
        return nil if result.empty?

        result.each { |item| item["later"] = true }
        @notice = I18n.t("map.itinerary.overnight_notice")
        result
      ensure
        @horizon_days = nil
        @latest = @depart_min + WINDOW
      end

      def found_after_lookahead(home, home_depart, found)
        @date = home
        @depart_min = home_depart
        @service_cache = {}
        @latest = @depart_min + WINDOW
        found
      end

      def lookahead_expired?
        @lookahead_deadline && Process.clock_gettime(Process::CLOCK_MONOTONIC) > @lookahead_deadline
      end

      def ride?(item)
        Array(item["legs"]).any? { |leg| leg["kind"] == "ride" }
      end

      def relaxed_candidates
        access_widen_steps.each do |wide|
          return [] if lookahead_expired?

          result = with_relaxed_limits(wide:) { collect_itineraries }.select { |item| ride?(item) }
          return result unless result.empty?
        end
        []
      end

      def no_stops_near?(place)
        stops_around(place, Geometry::ACCESS_METERS, 1).empty?
      end

      # Nearest stops on the same landmass: no road (or trail) crosses the sea.
      def stops_around(place, meters, limit)
        # Nobody drives to a summit: a peak's access stops are within hiking range.
        meters = [ meters, HIKE_MAX_METERS ].min if mountain_place?(place)
        found = @graph.stops_near(place["lat"], place["lon"], meters, limit: limit * 3)
        island = Landmass.of(place["lat"], place["lon"])
        found.select { |id, _| Landmass.of(@graph.stops[id]["lat"], @graph.stops[id]["lon"]) == island }.first(limit)
      end

      def with_relaxed_limits(wide:)
        saved = %i[@restrict_local_bus @min_lat @max_lat @min_lon @max_lon @access_meters @access_limit
                   @egress_stops @prune_clock @latest]
          .to_h { |name| [ name, instance_variable_get(name) ] }
        pad = @od_meters.to_f.clamp(RELAXED_PAD_RANGE.begin, RELAXED_PAD_RANGE.end)
        lat_pad = pad / 111_320.0
        lon_pad = pad / (111_320.0 * Math.cos(@origin["lat"].to_f * Math::PI / 180).abs.clamp(0.2, 1.0))
        @relaxing = true
        @restrict_local_bus = false
        @min_lat -= lat_pad
        @max_lat += lat_pad
        @min_lon -= lon_pad
        @max_lon += lon_pad
        @prune_clock = nil
        @latest = @depart_min + DAY_HORIZON * (@horizon_days || 1)
        if wide
          @access_meters, @access_limit = wide
          @egress_stops = stops_around(@destination, @access_meters, @access_limit)
        end
        yield
      ensure
        @relaxing = false
        saved&.each { |name, value| instance_variable_set(name, value) }
      end

      # Still nothing: walk if it is a few km; with taxi allowed, a shuttle hop
      # (clearly labelled as an estimate) so the rider can still get an answer.
      def last_resort_itinerary
        walk = direct_walk(WALK_FALLBACK_METERS)
        return walk if walk

        trailhead = trailhead_itinerary
        return trailhead if trailhead

        return nil unless @allow_taxi
        return nil unless Landmass.same?(@origin, @destination)

        distance = Geometry.meters(@origin["lat"], @origin["lon"], @destination["lat"], @destination["lon"])
        return nil if distance > TAXI_MAX_METERS

        minutes = taxi_minutes(distance)
        leg = walk_leg(@origin, @destination, @depart_min, @depart_min + minutes).merge(
          "shuttle" => true,
          "name" => I18n.t("map.itinerary.taxi")
        )
        itinerary = package([ leg ], "shuttle", @depart_min + minutes)
        itinerary["walk_minutes"] = 0
        itinerary
      end

      def with_relaxed_prune
        previous_prune = @prune_clock
        previous_latest = @latest
        @prune_clock = nil
        # Slow island ferries (and coaches) often board after the first 3h window
        # that a flight/HSR already filled.
        @latest = @depart_min + DAY_HORIZON
        yield
      ensure
        @prune_clock = previous_prune
        @latest = previous_latest
      end

      def route_ids_in(itineraries)
        Array(itineraries).each_with_object(Set.new) do |item, set|
          Array(item["legs"]).each do |leg|
            next unless leg["kind"] == "ride"

            id = leg["route_id"].to_s
            set << id if id.present?
          end
        end
      end

      # Rail carries most of the journey (not just a first / last connection).
      def long_rail?(itinerary)
        rail = Array(itinerary["legs"]).sum { |leg| leg["kind"] == "ride" && leg["mode"] == "rail" ? leg["minutes"].to_i : 0 }
        rail >= 60 && rail * 2 >= itinerary["duration_minutes"].to_i
      end

      def trunk_modes_in(itineraries)
        Array(itineraries).each_with_object(Set.new) do |item, set|
          Array(item["legs"]).each do |leg|
            next unless leg["kind"] == "ride"

            mode = leg["mode"].to_s
            if %w[hsr rail ferry flight].include?(mode) || (mode == "bus" && leg["minutes"].to_i >= 90)
              set << mode
            end
          end
        end
      end

      def search(profile)
        @profile = profile
        marked = prune_marked(seed_access)
        marked = prune_marked((marked + footpaths(marked)).uniq)
        consider_destination
        MAX_ROUNDS.times do
          break if marked.empty?

          @boarding = Array.new(@graph.stops.length)
          marked.each { |id| @boarding[id] = @best[id] }
          improved = []
          queue = {}
          marked.each do |stop_id|
            @graph.serving[stop_id].each do |pattern_index, offset|
              next unless pattern_usable?(pattern_index)

              current = queue[pattern_index]
              queue[pattern_index] = offset if current.nil? || offset < current
            end
          end
          queue.each do |pattern_index, from_offset|
            scan_pattern(pattern_index, from_offset, improved)
          end
          marked = prune_marked((improved + footpaths(improved)).uniq)
          consider_destination
          # Once we have a destination, drop labels that cannot beat it.
          marked = prune_marked(marked)
        end
        build_itinerary
      end

      def arrival_limit
        limits = [ @dest&.dig(:clock), @prune_clock ].compact
        limits.min
      end

      def prune_marked(stop_ids)
        limit = arrival_limit
        return stop_ids if limit.nil?

        stop_ids.select do |id|
          label = @best[id]
          label && label[:clock] < limit
        end
      end

      def mode_allowed?(mode)
        @allowed_modes.nil? || @allowed_modes.include?(mode.to_s)
      end

      def blocked_pattern?(pattern_index)
        route = @graph.route_at(@graph.patterns[pattern_index])
        return true if @allowed_modes && !@allowed_modes.include?(route["mode"].to_s)
        return true if @blocked_routes&.include?(route["id"].to_s)
        return true if @blocked_modes&.include?(route["mode"].to_s)

        false
      end

      def pattern_usable?(pattern_index)
        return false if blocked_pattern?(pattern_index)
        return true unless @restrict_local_bus

        route = @graph.route_at(@graph.patterns[pattern_index])
        return true unless route["mode"] == "bus"
        return true if route["id"].to_s.start_with?("inter_city")

        local_bus_pattern_ok?(pattern_index)
      end

      def local_bus_pattern_ok?(pattern_index)
        cached = @local_bus_ok[pattern_index]
        return cached unless cached.nil?

        stops = @graph.patterns[pattern_index]["stops"]
        @local_bus_ok[pattern_index] = stops.any? { |sid|
          @access_ids.include?(sid) || @egress_ids.include?(sid) || @gateway_ids.include?(sid)
        }
      end

      def local_bus_board_allowed?(pattern_index, stop_id, label)
        return true unless @restrict_local_bus

        route = @graph.route_at(@graph.patterns[pattern_index])
        return true unless route["mode"] == "bus"
        return true if route["id"].to_s.start_with?("inter_city")

        # First mile near origin, last mile near destination, or feeder to an
        # island ferry / airport gateway after a trunk ride.
        return true if @access_ids.include?(stop_id)
        return true if label[:rides].positive? && @egress_ids.include?(stop_id)
        return true if label[:rides].positive? && @gateway_ids.include?(stop_id)

        false
      end

      def seed_access
        @best = Array.new(@graph.stops.length)
        @dest = nil
        marked = []
        stops_around(@origin, @access_meters, @access_limit).each do |id, distance|
          walk = access_minutes(distance, @origin)
          relax(id, clock: @depart_min + walk, walk:, rides: 0, pred_kind: "access", pred: { "kind" => "access", "walk" => walk })
          marked << id
        end
        marked
      end

      # Classic RAPTOR: walk each pattern once, catching the earliest trip (or
      # headway) as boarding options appear — O(stops × trips), not O(stops² × trips).
      def scan_pattern(pattern_index, from_offset, improved)
        return if blocked_pattern?(pattern_index)

        pattern = @graph.patterns[pattern_index]
        trips, headways = cached_schedule(pattern_index, pattern)
        return if trips.empty? && headways.empty?

        stops = pattern["stops"]
        scan_trips(pattern_index, stops, from_offset, trips, improved) unless trips.empty?
        scan_headways(pattern_index, stops, from_offset, headways, improved) unless headways.empty?
      end

      def scan_trips(pattern_index, stops, from_offset, trips, improved)
        trip = nil
        delta = 0
        board_stop = nil
        board_index = nil
        board_label = nil
        board_dep = nil
        board_ready = nil
        dest_limit = arrival_limit

        (from_offset...stops.length).each do |offset|
          stop_id = stops[offset]

          if trip
            arrival = trip["times"][offset] + delta
            if arrival >= board_dep && (dest_limit.nil? || arrival < dest_limit)
              if relax_ride(stop_id, arrival, board_label, board_stop, pattern_index, board_index, offset, board_dep, trip:, delta:, ready: board_ready)
                improved << stop_id
              end
            end
          end

          label = @boarding[stop_id]
          next if label.nil?
          next unless local_bus_board_allowed?(pattern_index, stop_id, label)

          ready = label[:pred_kind] == "ride" ? label[:clock] + MIN_TRANSFER : label[:clock]
          best_dep = nil
          best_trip = nil
          best_delta = nil
          trips.each do |candidate|
            base = candidate["times"][offset]
            next if base.nil?

            dep = candidate_departure(base, ready)
            next if dep.nil?
            next if dest_limit && dep >= dest_limit

            if best_dep.nil? || dep < best_dep
              best_dep = dep
              best_trip = candidate
              best_delta = dep - base
            end
          end
          next if best_dep.nil?

          if trip.nil?
            trip = best_trip
            delta = best_delta
            board_stop = stop_id
            board_index = offset
            board_label = label
            board_dep = best_dep
            board_ready = ready
          else
            continuing = trip["times"][offset] + delta
            if best_dep < continuing
              trip = best_trip
              delta = best_delta
              board_stop = stop_id
              board_index = offset
              board_label = label
              board_dep = best_dep
              board_ready = ready
            end
          end
        end
      end

      def scan_headways(pattern_index, stops, from_offset, headways, improved)
        boarded = nil
        dest_limit = arrival_limit

        (from_offset...stops.length).each do |offset|
          stop_id = stops[offset]

          if boarded
            arrival = boarded[:dep] + boarded[:ride][boarded[:index]...offset].sum
            if dest_limit.nil? || arrival < dest_limit
              if relax_ride(stop_id, arrival, boarded[:label], boarded[:stop], pattern_index, boarded[:index], offset, boarded[:dep], headway: boarded[:every], ready: boarded[:ready])
                improved << stop_id
              end
            end
          end

          label = @boarding[stop_id]
          next if label.nil?
          next unless local_bus_board_allowed?(pattern_index, stop_id, label)

          ready = label[:pred_kind] == "ride" ? label[:clock] + MIN_TRANSFER : label[:clock]
          best_dep = nil
          best_band = nil
          headways.each do |band|
            dep = next_headway(ready, band)
            next if dep.nil?
            next if dest_limit && dep >= dest_limit

            if best_dep.nil? || dep < best_dep
              best_dep = dep
              best_band = band
            end
          end
          next if best_dep.nil?

          ride = Array(best_band["ride"]).map(&:to_i)
          continuing = boarded && (boarded[:dep] + boarded[:ride][boarded[:index]...offset].sum)
          if boarded.nil? || best_dep < continuing
            boarded = {
              label:,
              stop: stop_id,
              index: offset,
              dep: best_dep,
              ride:,
              every: best_band["every"],
              ready:
            }
          end
        end
      end

      def relax_ride(stop_id, clock, board, board_stop, pattern_index, board_index, alight_index, dep, trip: nil, delta: 0, headway: nil, ready: nil)
        pred = {
          "kind" => "ride",
          "from" => board_stop,
          "pattern" => pattern_index,
          "board_index" => board_index,
          "alight_index" => alight_index,
          "dep" => dep,
          "arr" => clock,
          "ready" => ready
        }
        if trip
          pred["train"] = trip["train"]
          pred["times"] = trip["times"]
          pred["delta"] = delta
        end
        pred["headway"] = headway if headway
        relax(stop_id, clock:, walk: board[:walk], rides: board[:rides] + 1, pred_kind: "ride", pred:)
      end

      def footpaths(stop_ids)
        reached = []
        stop_ids.uniq.each do |stop_id|
          label = @best[stop_id]
          next if label.nil?

          @graph.foot[stop_id].each do |target, minutes|
            clock = label[:clock] + minutes
            next unless relax(
              target,
              clock:,
              walk: label[:walk] + minutes,
              rides: label[:rides],
              pred_kind: "walk",
              pred: { "kind" => "walk", "from" => stop_id, "minutes" => minutes }
            )

            reached << target
          end
        end
        reached
      end

      def consider_destination
        Array(@egress_stops).each do |id, distance|
          label = @best[id]
          next if label.nil?

          walk = access_minutes(distance, @destination)
          clock = label[:clock] + walk
          walk_total = label[:walk] + walk
          rides = label[:rides]
          transfers = [ rides - 1, 0 ].max
          score = clock + (@profile[:walk_weight] - 1) * walk_total + @profile[:transfer_penalty] * transfers
          next unless @dest.nil? || score < @dest[:score] || (score == @dest[:score] && clock < @dest[:clock])

          @dest = { clock:, walk: walk_total, rides:, score:, from: id, egress: walk }
        end
      end

      def relax(stop_id, clock:, walk:, rides:, pred_kind:, pred:)
        limit = arrival_limit
        return false if limit && clock >= limit

        stop = @graph.stops[stop_id]
        lat = stop["lat"].to_f
        lon = stop["lon"].to_f
        return false if lat < @min_lat || lat > @max_lat || lon < @min_lon || lon > @max_lon

        transfers = [ rides - 1, 0 ].max
        score = clock + (@profile[:walk_weight] - 1) * walk + @profile[:transfer_penalty] * transfers
        current = @best[stop_id]
        return false if current && (score > current[:score] || (score == current[:score] && clock >= current[:clock]))

        @best[stop_id] = { clock:, walk:, rides:, score:, pred_kind:, pred:, stop_id: }
        true
      end

      def build_itinerary
        return nil if @dest.nil?

        legs = []
        if @dest[:egress].positive?
          stop = @graph.stops[@dest[:from]]
          legs.unshift(walk_leg(stop, @destination, @dest[:clock] - @dest[:egress], @dest[:clock]))
        end
        cursor = @dest[:from]
        while cursor
          label = @best[cursor]
          pred = label[:pred]
          case pred["kind"]
          when "access"
            if pred["walk"].to_i.positive?
              stop = @graph.stops[cursor]
              legs.unshift(walk_leg(@origin, stop, @depart_min, @depart_min + pred["walk"]))
            end
            break
          when "walk"
            from = @graph.stops[pred["from"]]
            to = @graph.stops[cursor]
            legs.unshift(walk_leg(from, to, label[:clock] - pred["minutes"], label[:clock]))
            cursor = pred["from"]
          when "ride"
            legs.unshift(ride_leg(pred))
            cursor = pred["from"]
          else
            break
          end
        end
        package(collapse_rail_legs(legs), @profile["id"], @dest[:clock])
      end

      # TRA often hops 縱貫→山線→台東 as separate patterns; show one 台鐵 leg and
      # concatenate every corridor segment that was ridden.
      def collapse_rail_legs(legs)
        result = []
        index = 0
        while index < legs.length
          leg = legs[index]
          unless leg["kind"] == "ride" && leg["mode"] == "rail"
            result << leg
            index += 1
            next
          end

          merged = leg.deep_dup
          index += 1
          while index < legs.length
            nxt = legs[index]
            if nxt["kind"] == "walk" && legs[index + 1] && legs[index + 1]["kind"] == "ride" && legs[index + 1]["mode"] == "rail"
              index += 1
              next
            end
            break unless nxt["kind"] == "ride" && nxt["mode"] == "rail"

            merge_rail_leg!(merged, nxt)
            index += 1
          end
          result << decorate_rail_leg!(merged)
        end
        result
      end

      def merge_rail_leg!(into, other)
        into["to"] = other["to"]
        into["alight_at"] = other["alight_at"]
        into["minutes"] = minutes_between(into["board_at"], into["alight_at"])
        into["geometry"] = concat_latlngs(into["geometry"], other["geometry"])
        if into["stops"].is_a?(Array) && other["stops"].is_a?(Array)
          into["stops"] = into["stops"] + other["stops"].drop(1)
        elsif other["stops"].is_a?(Array)
          into["stops"] = other["stops"]
        end
        if into["train_number"].present? && into["train_number"] == other["train_number"]
          # through-running: keep the shared train and its departure list
        elsif other["train_number"].present? && into["train_number"].blank?
          into["train_number"] = other["train_number"]
          into["departures"] = other["departures"] if other["departures"]
        end
        into["route_id"] = [ into["route_id"], other["route_id"] ].compact.join("+")
      end

      def decorate_rail_leg!(leg)
        leg["name"] = I18n.t("map.itinerary.kinds.rail", default: "台鐵")
        leg["color"] ||= "#003366"
        leg
      end

      def concat_latlngs(left, right)
        a = Array(left)
        b = Array(right)
        return b if a.empty?
        return a if b.empty?

        if a.last.is_a?(Array) && b.first.is_a?(Array) && a.last[0] == b.first[0] && a.last[1] == b.first[1]
          a + b.drop(1)
        else
          a + b
        end
      end

      def minutes_between(from_iso, to_iso)
        start = Time.zone.parse(from_iso.to_s) rescue nil
        finish = Time.zone.parse(to_iso.to_s) rescue nil
        return 0 unless start && finish

        ((finish - start) / 60).round
      end

      # The published flight track ends at the aerodrome reference point; the
      # stops sit at the passenger terminals. Join them so the drawn line
      # meets the pedestrian route instead of stopping short of it.
      def anchor_to_terminals(geometry, from, to)
        line = Array(geometry).map { |lat, lon| [ lat, lon ] }
        return line if line.length < 2

        head = [ from["lat"].to_f, from["lon"].to_f ]
        tail = [ to["lat"].to_f, to["lon"].to_f ]
        line.unshift(head) if Geometry.meters(head[0], head[1], line.first[0], line.first[1]) > 30
        line << tail if Geometry.meters(tail[0], tail[1], line.last[0], line.last[1]) > 30
        line
      end

      def ride_leg(pred)
        pattern = @graph.patterns[pred["pattern"]]
        route = @graph.route_at(pattern)
        ids = pattern["stops"][pred["board_index"]..pred["alight_index"]]
        points = ids.map { |id| @graph.stops[id] }
        from = points.first
        to = points.last
        # Clip the published shape — never redraw a stop-to-stop polyline when
        # the route GeoJSON is available (outbound/inbound chosen via vias).
        geometry = Geometry.clip_geojson(
          route["geojson"],
          from["lat"], from["lon"],
          to["lat"], to["lon"],
          via: points[1...-1]
        )
        # A through train filed under another line: follow the stitched TRA
        # track instead of a stop-to-stop chord.
        geometry ||= TraTrack.path(points) if route["mode"] == "rail"
        # Ferry / flight (and any missing shape) still need a drawable chord.
        geometry ||= points.map { |stop| [ stop["lat"], stop["lon"] ] }
        geometry = anchor_to_terminals(geometry, from, to) if route["mode"] == "flight"
        name = route["mode"] == "rail" ? I18n.t("map.itinerary.kinds.rail", default: "台鐵") : route["name"]
        leg = {
          "kind" => "ride",
          "mode" => route["mode"],
          "name" => name,
          "route_id" => route["id"],
          "color" => route["color"],
          "from" => place_point(from),
          "to" => place_point(to),
          "board_at" => iso(pred["dep"]),
          "alight_at" => iso(pred["arr"]),
          "minutes" => pred["arr"] - pred["dep"],
          "geometry" => geometry
        }
        leg["line_name"] = route["name"] if route["mode"] == "rail" && route["name"].present?
        leg["train_number"] = pred["train"] if pred["train"].present?
        leg["headway_minutes"] = pred["headway"] if pred["headway"]
        # Every stop on the ride (coordinates let the map label them when
        # zoomed in); timetable trips also carry per-stop times.
        times = pred["times"].is_a?(Array) ? pred["times"] : nil
        delta = pred["delta"].to_i
        leg["stops"] = points.each_with_index.map do |stop, index|
          entry = { "name" => stop["name"], "lat" => stop["lat"].to_f, "lon" => stop["lon"].to_f }
          clock = times && times[pred["board_index"] + index]
          entry["time"] = iso(clock + delta) if clock
          entry
        end
        departures = listed_departures(pattern, pred)
        if departures.any?
          leg["departures"] = departures.first(DEPARTURE_CAP)
          omitted = departures.length - leg["departures"].length
          leg["departures_omitted"] = omitted if omitted.positive?
        end
        leg
      end

      def listed_departures(pattern, pred)
        rows = listed_trip_departures(pattern, pred)
        rows = listed_headway_departures(pattern, pred) if rows.empty?
        rows
      end

      def listed_trip_departures(pattern, pred)
        return [] unless pred["times"].is_a?(Array)

        ready = pred["ready"] || pred["dep"]
        horizon = @depart_min + DAY_HORIZON
        rows = []
        active_services(pattern).each do |service|
          Array(service["trips"]).each do |trip|
            times = trip["times"]
            base = times[pred["board_index"]]
            next if base.nil?

            [ 0, 1440 ].each do |shift|
              departure = base + shift
              arrival = times[pred["alight_index"]] + shift
              next if departure < ready || departure > horizon || arrival < departure

              rows << {
                "train_number" => trip["train"],
                "board_at" => iso(departure),
                "alight_at" => iso(arrival),
                "chosen" => trip["train"] == pred["train"] && departure == pred["dep"]
              }
            end
          end
        end
        rows.uniq { |row| [ row["train_number"], row["board_at"] ] }.sort_by { |row| row["board_at"] }
      end

      def listed_headway_departures(pattern, pred)
        ride_minutes = pred["arr"].to_i - pred["dep"].to_i
        return [] if ride_minutes <= 0

        ready = pred["ready"] || pred["dep"]
        horizon = @depart_min + DAY_HORIZON
        rows = []
        active_services(pattern).each do |service|
          Array(service["headways"]).each do |band|
            every = band["every"].to_i
            start_min = band["start"].to_i
            finish = band["end"].to_i
            next if every <= 0 || finish < start_min

            clock = start_min
            clock += every while clock < ready
            while clock <= finish && clock <= horizon && rows.length < DEPARTURE_CAP
              rows << {
                "board_at" => iso(clock),
                "alight_at" => iso(clock + ride_minutes),
                "chosen" => clock == pred["dep"]
              }
              clock += every
            end
          end
        end
        rows.uniq { |row| row["board_at"] }.sort_by { |row| row["board_at"] }
      end

      def walk_leg(from, to, depart_min, arrive_min)
        {
          "kind" => "walk",
          "mode" => "walk",
          "name" => I18n.t("map.itinerary.walk"),
          "from" => place_point(from),
          "to" => place_point(to),
          "board_at" => iso(depart_min),
          "alight_at" => iso(arrive_min),
          "minutes" => arrive_min - depart_min,
          # Chord first; decorate_street_paths! swaps in the OSM footpath.
          "geometry" => chord_geometry(from, to)
        }
      end

      # Walk → YouBike → walk, planned from the live station snapshot.
      def bike_itinerary
        plan = BikeRoute.plan(origin: @origin, destination: @destination, stations: YoubikeFeed.call.stations)
        return nil unless plan

        legs = []
        clock = @depart_min
        if plan[:walk_in].positive?
          legs << walk_leg(@origin, bike_point(plan[:start]), clock, clock + plan[:walk_in])
          clock += plan[:walk_in]
        end
        legs << bike_leg(plan, clock, clock + plan[:ride_minutes])
        clock += plan[:ride_minutes]
        if plan[:walk_out].positive?
          legs << walk_leg(bike_point(plan[:finish]), @destination, clock, clock + plan[:walk_out])
          clock += plan[:walk_out]
        end

        itinerary = package(legs, "bike", clock)
        itinerary["signature"] = "bike:#{plan[:start][:id]}:#{plan[:finish][:id]}" if itinerary
        itinerary
      end

      def bike_leg(plan, depart_min, arrive_min)
        from = bike_point(plan[:start])
        to = bike_point(plan[:finish])
        {
          "kind" => "ride",
          "mode" => "bike",
          "name" => I18n.t("map.itinerary.kinds.bike", default: "YouBike"),
          "route_id" => "youbike",
          "color" => "#16a34a",
          "from" => from,
          "to" => to,
          "board_at" => iso(depart_min),
          "alight_at" => iso(arrive_min),
          "minutes" => arrive_min - depart_min,
          # Chord first; decorate_street_paths! swaps in the OSM bike path
          # (cycleway / sidewalk-with-bike-lane preferred over carriageway).
          "geometry" => chord_geometry(from, to),
          "bikes_at_pickup" => plan[:start][:bikes],
          "docks_at_drop" => plan[:finish][:docks],
          "snapshot_at" => plan[:start][:updated_at]
        }
      end

      def bike_point(station)
        { "name" => "YouBike #{station[:name]}", "lat" => station[:lat], "lon" => station[:lng] }
      end

      def chord_geometry(from, to)
        [ [ from["lat"], from["lon"] ], [ to["lat"], to["lon"] ] ]
      end

      # Parallel OSRM foot/bike paths for walk + YouBike legs: "foot" follows
      # the sidewalk/footway geometry and "bike" prefers the cycleway /
      # sidewalk-with-bike-lane over the carriageway (never the driving
      # profile — see StreetPath). Transit walk access keeps RAPTOR
      # minutes; walk/bike profiles retime from path length.
      def decorate_street_paths!(itineraries)
        mark_shuttle_transfers!(itineraries)
        return itineraries unless StreetPath.enabled?

        jobs = street_jobs(itineraries)
        return itineraries if jobs.empty?

        paths = fetch_street_paths(jobs)
        jobs.each do |job|
          path = paths[street_job_key(job)]
          next unless path

          leg = itineraries.dig(job[:itinerary_index], "legs", job[:leg_index])
          next unless leg

          leg["geometry"] = path["geometry"]
          leg["path_meters"] = path["meters"]
          leg["path_seconds"] = path["seconds"] if path["seconds"]
          leg["street_profile"] = path["profile"] || job[:profile]
          leg["street_names"] = path["street_names"] if path["street_names"].present?
          next unless job[:refine]

          minutes = case job[:profile]
          when "bike" then BikeRoute.ride_minutes(path["meters"])
          when "car" then taxi_path_minutes(path)
          else Geometry.walk_minutes(path["meters"])
          end
          leg["minutes"] = minutes if minutes.positive?
        end

        Array(itineraries).each do |itinerary|
          next unless %w[walk bike shuttle].include?(itinerary["profile"].to_s)

          retime_path_itinerary!(itinerary)
        end
        itineraries
      end

      # A "walk" transfer longer than anyone would walk (harbor ↔ airport on an
      # island is 5–10 km) is really a shuttle / taxi hop: keep the straight
      # line, call it 接駁 and don't count it as walking or sidewalk-route it.
      # Peak approaches stay labelled as hikes even when taxi is off.
      def mark_shuttle_transfers!(itineraries)
        Array(itineraries).each do |itinerary|
          next if %w[walk bike shuttle].include?(itinerary["profile"].to_s)

          Array(itinerary["legs"]).each do |leg|
            next unless leg["kind"] == "walk"

            from = leg["from"]
            to = leg["to"]
            next unless from && to
            next if Geometry.meters(from["lat"], from["lon"], to["lat"], to["lon"]) <= SHUTTLE_TRANSFER_METERS

            if hike_leg?(leg) && Geometry.meters(from["lat"], from["lon"], to["lat"], to["lon"]) <= HIKE_MAX_METERS
              leg["hike"] = true
              leg["name"] = I18n.t("map.itinerary.hike", default: "登山步行")
              next
            end
            next unless @allow_taxi

            leg["shuttle"] = true
            leg["name"] = I18n.t("map.itinerary.shuttle", default: "接駁")
            itinerary["walk_minutes"] = [ itinerary["walk_minutes"].to_i - leg["minutes"].to_i, 0 ].max
          end
        end
      end

      # Nothing public reaches a peak: a taxi to the nearest roadside stop, then
      # the hike, instead of a taxi "to the summit". Requires allow_taxi for the
      # drive; a short trailhead hike alone still works without it.
      def trailhead_itinerary
        peak_is_destination = mountain_place?(@destination)
        peak = peak_is_destination ? @destination : (mountain_place?(@origin) ? @origin : nil)
        return nil if peak.nil? || (peak_is_destination && mountain_place?(@origin))
        return nil unless Landmass.same?(@origin, @destination)

        id, = stops_around(peak, HIKE_MAX_METERS, 1).first
        return nil unless id

        stop = @graph.stops[id]
        trailhead = { "name" => stop["name"].to_s, "lat" => stop["lat"], "lon" => stop["lon"] }
        other = peak_is_destination ? @origin : @destination
        drive = Geometry.meters(other["lat"], other["lon"], trailhead["lat"], trailhead["lon"])
        return nil if drive > TAXI_MAX_METERS

        hike = Geometry.meters(trailhead["lat"], trailhead["lon"], peak["lat"], peak["lon"])
        taxi_min = drive > 200 ? taxi_minutes(drive) : 0
        return nil if taxi_min.positive? && !@allow_taxi

        hike_min = hike_minutes(hike)
        from_other = peak_is_destination
        t0 = @depart_min
        legs = []
        if from_other
          legs << taxi_leg(other, trailhead, t0, t0 + taxi_min) if taxi_min.positive?
          legs << hike_leg_for(trailhead, peak, t0 + taxi_min, t0 + taxi_min + hike_min)
        else
          legs << hike_leg_for(peak, trailhead, t0, t0 + hike_min)
          legs << taxi_leg(trailhead, other, t0 + hike_min, t0 + hike_min + taxi_min) if taxi_min.positive?
        end
        itinerary = package(legs, "shuttle", t0 + taxi_min + hike_min)
        itinerary["walk_minutes"] = hike_min
        itinerary
      end

      def taxi_leg(from, to, depart_min, arrive_min)
        walk_leg(from, to, depart_min, arrive_min).merge("shuttle" => true, "name" => I18n.t("map.itinerary.taxi"))
      end

      def hike_leg_for(from, to, depart_min, arrive_min)
        walk_leg(from, to, depart_min, arrive_min).merge("hike" => true, "name" => I18n.t("map.itinerary.hike", default: "登山步行"))
      end

      # A long walk leg that starts or ends at a peak / trail place.
      def hike_leg?(leg)
        same = ->(point, place) {
          point && place && Geometry.meters(point["lat"], point["lon"], place["lat"], place["lon"]) < 30
        }
        (same.call(leg["to"], @destination) && mountain_place?(@destination)) ||
          (same.call(leg["from"], @origin) && mountain_place?(@origin))
      end

      def street_profile_for(leg)
        return nil if leg["hike"] # trails are not in the street network: keep the chord
        return "bike" if leg["mode"].to_s == "bike"
        return "car" if leg["shuttle"]
        return "foot" if leg["kind"].to_s == "walk"

        nil
      end

      def street_jobs(itineraries)
        jobs = []
        Array(itineraries).each_with_index do |itinerary, itinerary_index|
          refine = %w[walk bike shuttle].include?(itinerary["profile"].to_s)
          Array(itinerary["legs"]).each_with_index do |leg, leg_index|
            profile = street_profile_for(leg)
            next unless profile

            from = leg["from"]
            to = leg["to"]
            next unless from && to

            jobs << {
              itinerary_index:,
              leg_index:,
              profile:,
              refine:,
              from_lat: from["lat"],
              from_lon: from["lon"],
              to_lat: to["lat"],
              to_lon: to["lon"]
            }
          end
        end
        jobs
      end

      def street_job_key(job)
        [
          job[:profile],
          job[:from_lat].to_f.round(5),
          job[:from_lon].to_f.round(5),
          job[:to_lat].to_f.round(5),
          job[:to_lon].to_f.round(5)
        ]
      end

      def fetch_street_paths(jobs)
        unique = jobs.uniq { |job| street_job_key(job) }
        mutex = Mutex.new
        paths = {}
        threads = unique.map { |job|
          Thread.new do
            path = StreetPath.route(
              job[:from_lat], job[:from_lon], job[:to_lat], job[:to_lon],
              profile: job[:profile]
            )
            mutex.synchronize { paths[street_job_key(job)] = path } if path
          end
        }
        budget = unique.any? { |job| job[:profile] == "car" } ? [ STREET_PATH_BUDGET, CAR_PATH_BUDGET ].max : STREET_PATH_BUDGET
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + budget
        threads.each do |thread|
          remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
          break if remaining <= 0 && !thread.join(0)

          thread.join([ remaining, 0 ].max)
        end
        # Late lookups keep running (they fill the cache); legs that missed
        # the budget keep their straight chord for this response.
        mutex.synchronize { paths.dup }
      end

      def retime_path_itinerary!(itinerary)
        clock = @depart_min
        Array(itinerary["legs"]).each do |leg|
          minutes = leg["minutes"].to_i
          leg["board_at"] = iso(clock)
          clock += minutes
          leg["alight_at"] = iso(clock)
        end
        itinerary["depart_at"] = iso(@depart_min)
        itinerary["arrive_at"] = iso(clock)
        itinerary["duration_minutes"] = clock - @depart_min
        itinerary["walk_minutes"] = Array(itinerary["legs"]).sum { |leg|
          leg["kind"] == "walk" && !leg["shuttle"] ? leg["minutes"].to_i : 0
        }
      end

      # A shuttle hop inside a transit trip was timed from the straight line;
      # the road can be much longer (mountain valleys). Once the road route is
      # known, stretch the hop to its real drive time: later arrival for a
      # last hop, and drop trips whose next departure it would now miss.
      def reset_search_state!
        @date = @depart_at.to_date
        @service_cache = {}
        @latest = @initial_latest
        @prune_clock = @initial_prune_clock
        @notice = nil
        @relaxed = nil
        @relaxing = false
      end

      def reconcile_shuttle_times(itineraries)
        itineraries.select do |itinerary|
          next true if %w[walk bike shuttle].include?(itinerary["profile"].to_s)

          legs = itinerary["legs"]
          legs.each_with_index.all? do |leg, index|
            next true unless leg["shuttle"] && leg["path_meters"].to_f.positive?

            needed = taxi_path_minutes("meters" => leg["path_meters"], "seconds" => leg["path_seconds"])
            extra = needed - leg["minutes"].to_i
            next true unless extra.positive?

            @shuttle_ratio = [ @shuttle_ratio.to_f, (needed.to_f / [ leg["minutes"].to_i, 1 ].max) ].max

            leg["minutes"] = needed
            leg["alight_at"] = shift_iso(leg["board_at"], needed)
            following = legs[index + 1]
            if following
              next false if Time.zone.parse(following["board_at"]) < Time.zone.parse(leg["alight_at"])
            else
              itinerary["arrive_at"] = leg["alight_at"]
              itinerary["duration_minutes"] = itinerary["duration_minutes"].to_i + extra
            end
            true
          end
        end
      end

      def shift_iso(iso, minutes)
        (Time.zone.parse(iso) + minutes.minutes).iso8601
      end

      # Drive time from the road route (when the server gave one) plus the wait.
      def taxi_path_minutes(path)
        seconds = path["seconds"].to_f
        return taxi_minutes(path["meters"].to_f) unless seconds.positive?

        [ (seconds / 60.0).ceil + TAXI_WAIT_MINUTES, 1 ].max
      end

      def direct_walk(limit = WALK_ONLY_METERS)
        distance = Geometry.meters(@origin["lat"], @origin["lon"], @destination["lat"], @destination["lon"])
        return nil if distance > limit

        minutes = Geometry.walk_minutes(distance)
        return nil if minutes <= 0

        package(
          [ walk_leg(@origin, @destination, @depart_min, @depart_min + minutes) ],
          "walk",
          @depart_min + minutes
        )
      end

      def package(legs, profile, arrive_min)
        return nil if legs.empty?

        arrive = arrive_min
        rides = legs.count { |leg| leg["kind"] == "ride" }
        {
          "profile" => profile,
          "depart_at" => iso(@depart_min),
          "arrive_at" => iso(arrive),
          "duration_minutes" => arrive - @depart_min,
          "transfers" => [ rides - 1, 0 ].max,
          "walk_minutes" => legs.sum { |leg| leg["kind"] == "walk" ? leg["minutes"].to_i : 0 },
          "legs" => legs,
          "signature" => legs.select { |leg| leg["kind"] == "ride" }.map { |leg| "#{leg['route_id']}:#{leg['from']['name']}:#{leg['to']['name']}" }.join("|").presence || "walk"
        }
      end

      def place_point(point)
        { "name" => point["name"].to_s, "lat" => point["lat"].to_f, "lon" => point["lon"].to_f }
      end

      def iso(minutes)
        day = @date + (minutes / 1440)
        clock = minutes % 1440
        Time.zone.local(day.year, day.month, day.day, clock / 60, clock % 60).iso8601
      end

      # Trips / headway bands of the services running on the search date,
      # flattened once per pattern instead of on every scan.
      def cached_schedule(pattern_index, pattern)
        @service_cache[pattern_index] ||= begin
          services = active_services(pattern)
          [
            services.flat_map { |service| service["trips"] || [] },
            services.flat_map { |service| service["headways"] || [] }
          ]
        end
      end

      def active_services(pattern)
        pattern["services"].filter_map do |code, body|
          body if service_active?(code, @date)
        end
      end

      def service_active?(code, date)
        return true if code == "daily"
        return code == "date_#{date.iso8601}" if code.start_with?("date_")
        return code.delete_prefix("dow_").include?(date.cwday.to_s) if code.start_with?("dow_")
        return ServiceCalendarResolver.fingerprint_matches_date?(code, date) if code.start_with?("sd_")
        return date.saturday? || date.sunday? if code == "holiday"

        ServiceCalendarResolver.weekday_simple_code_for_date(date) == code
      end

      def candidate_departure(time, ready)
        return nil if time.nil?

        return time if time >= ready && time <= @latest

        shifted = time + 1440
        shifted >= ready && shifted <= @latest ? shifted : nil
      end

      def next_headway(ready, band)
        start_min = band["start"]
        finish = band["end"]
        every = band["every"]
        return nil if every <= 0 || finish < start_min

        # Today's band first, then the same band tomorrow (as scan_trips does
        # for timetabled trips), so an evening search still finds the morning boat.
        [ 0, 1440 ].each do |shift|
          first = start_min + shift
          departure = ready <= first ? first : first + ((ready - first).to_f / every).ceil * every
          next if departure > finish + shift
          return nil if departure > @latest

          return departure
        end
        nil
      end
    end
  end
end
