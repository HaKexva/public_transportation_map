# frozen_string_literal: true

module Transit
  # Live ferry positions for visible ferry routes (near wall-clock "now" only).
  # AIS fixes come from MarineTraffic (API key) or 航港局 Taiwan AIS.
  class FerryLivePositionQuery
    CLOCK_ZONE = ActiveSupport::TimeZone["Taipei"]
    NEAR_NOW_SECONDS = LiveVehicleOverlay::NEAR_NOW_SECONDS
    COLOR = Geojson::FerryCatalog::COLOR
    # Spatial-only matches (no name/MMSI hint) must be this close to the route.
    # Only short urban / lake lines — island corridors attract too many harbor craft.
    MAX_SPATIAL_KM = 2.5
    SPATIAL_ROUTES = %w[
      cijin_ferry
      kw2_cijin_ferry
      tamsui_bali_ferry
      dadaocheng_tamsui_ferry
      tamsui_fishermans_wharf_ferry
      sun_moon_lake_ferry
    ].freeze

    # Name / MMSI hints for domestic passenger boats that serve our catalog lines.
    ROUTE_VESSELS = {
      "cijin_ferry" => {
        names: [ /\bCHI FU\b/i, /\bCHI GU\b/i, /\bHAPPI+NESS\b/i ],
        mmsis: %w[416005445 416002225 416003976]
      },
      "kw2_cijin_ferry" => {
        names: [ /\bHAPPI+NESS\b/i ],
        mmsis: %w[416003976]
      },
      "liuqiu_ferry" => {
        names: [ /\bTAI ?FU\b/i, /\bDA FU\b/i, /\bGUANG HUI\b/i, /\bLEUCO SAPPHIRE\b/i, /\bCHERNG SHYANG\b/i, /\bHAE YANG\b/i ],
        mmsis: %w[416004734 416004735 416006391 416003027 416006841 416006842 416005336]
      },
      "green_island_ferry" => {
        names: [ /\bGREEN ISLAND STAR\b/i ],
        mmsis: %w[416004456 416000321]
      },
      "orchid_island_ferry" => {
        names: [ /\bORCHID\b/i, /\bLAN YU\b/i ],
        mmsis: []
      },
      "budai_penghu_ferry" => {
        names: [ /\bPESCADORES\b/i, /\bRIKULAU\b/i, /\bBLUE MAGPIE\b/i ],
        mmsis: %w[416004238 416005693 416005694]
      },
      "kaohsiung_penghu_ferry" => {
        names: [ /\bTAI ?HWA\b/i, /\bTAIHWA\b/i, /\bNANHAI STAR\b/i, /\bAN TONG\b/i ],
        mmsis: %w[416100010 416247800 416006242]
      },
      "keelung_matsu_ferry" => {
        names: [ /\bTAIMA\b/i, /\bTAI ?MA\b/i, /\bNEW TAIMA\b/i, /\bSOUTH-?NORTH STAR\b/i ],
        mmsis: %w[416011000 416009193 416006773 416006774]
      },
      "tamsui_bali_ferry" => { names: [], mmsis: [] },
      "dadaocheng_tamsui_ferry" => { names: [], mmsis: [] },
      "tamsui_fishermans_wharf_ferry" => { names: [], mmsis: [] },
      "sun_moon_lake_ferry" => { names: [], mmsis: [] }
    }.freeze

    def initialize(at:, route_ids:, feed: nil)
      @at = at.in_time_zone(CLOCK_ZONE)
      @route_ids = Array(route_ids).map(&:to_s).reject(&:blank?).uniq
      @feed = feed
      @meta = { gps: false, ferry_gps: false, stale: false, applied: false, provider: nil }
    end

    attr_reader :meta

    def call
      return [] if @route_ids.empty?
      return [] unless near_now?
      return [] unless wanted_slugs.any?

      result = feed_result
      @meta[:stale] = true if result.stale?
      @meta[:provider] = result.provider

      vehicles = assign_vessels(Array(result.vessels))
      if vehicles.any?
        @meta[:gps] = true
        @meta[:ferry_gps] = true
        @meta[:applied] = true
      end
      vehicles
    rescue StandardError => e
      Rails.logger.warn("[FerryLivePositionQuery] #{e.class}: #{e.message}")
      []
    end

    def near_now?
      (@at - CLOCK_ZONE.now).abs <= NEAR_NOW_SECONDS
    end

    private

    def wanted_slugs
      @wanted_slugs ||= @route_ids.select { |id| FerryScheduleCatalog.fetch(id) && route_stations(id) }
    end

    def feed_result
      return @feed.call if @feed.respond_to?(:call)

      MarineTrafficFeed.call
    end

    def assign_vessels(vessels)
      claimed = {}
      vessels.filter_map do |vessel|
        match = best_route_for(vessel, claimed)
        next unless match

        claimed[match[:slug]] ||= []
        claimed[match[:slug]] << vessel[:id]
        serialize(vessel, match)
      end
    end

    def best_route_for(vessel, claimed)
      candidates = wanted_slugs.filter_map do |slug|
        score = score_vessel(vessel, slug)
        next if score.nil? || score <= 0

        { slug: slug, score: score, direction: direction_for(vessel, slug) }
      end
      return nil if candidates.empty?

      best = candidates.max_by { |row| row[:score] }
      return nil if best[:score] < 40

      # Prefer unused routes when two lines share a harbor (鼓山／棧貳庫).
      exclusive = candidates.select { |row| claimed[row[:slug]].blank? }
      pick = exclusive.max_by { |row| row[:score] } || best
      pick
    end

    def score_vessel(vessel, slug)
      stations = route_stations(slug)
      return nil unless stations

      name = vessel[:name].to_s
      mmsi = vessel[:mmsi].to_s
      hints = ROUTE_VESSELS[slug] || {}
      mmsi_hit = Array(hints[:mmsis]).include?(mmsi)
      name_hit = Array(hints[:names]).any? { |pattern| name.match?(pattern) }
      distance = corridor_distance_km(vessel[:lat], vessel[:lng], stations)
      return nil if distance.nil?

      if mmsi_hit || name_hit
        # Named / MMSI boats stay on their line even when idle in another harbor.
        score = mmsi_hit ? 100 : 90
        score += 5 if passenger_or_hsc?(vessel[:ship_type])
        score -= [ distance, 80 ].min * 0.05
        return score
      end

      # Unknown boats: only when clearly on a short harbor / lake corridor.
      return nil unless SPATIAL_ROUTES.include?(slug)
      return nil unless passenger_or_hsc?(vessel[:ship_type])
      return nil if distance > MAX_SPATIAL_KM

      25 + [ 20 - (distance * 8), 0 ].max
    end

    def serialize(vessel, match)
      slug = match[:slug]
      stations = route_stations(slug)
      from = stations.first
      to = stations.last
      if match[:direction] == "reverse"
        from, to = to, from
      end
      provider = vessel[:provider].presence || "mot_ais"
      label = vessel[:name].presence || vessel[:mmsi].presence || vessel[:id]

      {
        id: "ferry:#{slug}:#{vessel[:id]}",
        train_number: label,
        label: label,
        route_id: slug,
        system_id: "ferry",
        color: COLOR,
        lat: vessel[:lat],
        lng: vessel[:lng],
        progress: 0.0,
        delay_seconds: 0,
        status: (vessel[:speed_kt].to_f < 0.5 ? "stopped" : "on_time"),
        destination_name: to[:name],
        from_station_ref: from[:ref],
        to_station_ref: to[:ref],
        from_station_name: from[:name],
        to_station_name: to[:name],
        position_source: provider == "marinetraffic" ? "marinetraffic" : "mot_ais",
        delay_source: provider == "marinetraffic" ? "marinetraffic" : "mot_ais",
        direction: match[:direction],
        azimuth: vessel[:azimuth],
        speed_kmh: knots_to_kmh(vessel[:speed_kt]),
        service_kind: "through"
      }
    end

    def direction_for(vessel, slug)
      stations = route_stations(slug)
      return "forward" if stations.nil? || stations.length < 2

      from = stations.first
      to = stations.last
      to_from = haversine_km(vessel[:lat], vessel[:lng], from[:lat], from[:lon])
      to_to = haversine_km(vessel[:lat], vessel[:lng], to[:lat], to[:lon])
      # Closer to the destination pier ⇒ treat as heading that way.
      to_to <= to_from ? "forward" : "reverse"
    end

    def route_stations(slug)
      Geojson::FerryCatalog::FALLBACK_STATIONS_BY_SLUG[slug.to_s]
    end

    def passenger_or_hsc?(ship_type)
      type = ship_type.to_i
      (60..69).cover?(type) || (40..49).cover?(type)
    end

    def corridor_distance_km(lat, lng, stations)
      return nil if stations.blank?

      pier_dist = stations.map { |s| haversine_km(lat, lng, s[:lat], s[:lon]) }.min
      segment_dist =
        stations.each_cons(2).map do |a, b|
          point_to_segment_km(lat, lng, a[:lat], a[:lon], b[:lat], b[:lon])
        end.min
      [ pier_dist, segment_dist ].compact.min
    end

    def point_to_segment_km(lat, lng, lat1, lon1, lat2, lon2)
      # Equirectangular projection for short Taiwan coastal segments.
      x = (lng - lon1) * Math.cos(((lat1 + lat2) / 2.0) * Math::PI / 180.0)
      y = (lat - lat1)
      dx = (lon2 - lon1) * Math.cos(((lat1 + lat2) / 2.0) * Math::PI / 180.0)
      dy = (lat2 - lat1)
      denom = (dx * dx) + (dy * dy)
      t = denom.zero? ? 0.0 : (((x * dx) + (y * dy)) / denom).clamp(0.0, 1.0)
      proj_lat = lat1 + (t * (lat2 - lat1))
      proj_lon = lon1 + (t * (lon2 - lon1))
      haversine_km(lat, lng, proj_lat, proj_lon)
    end

    def haversine_km(lat1, lon1, lat2, lon2)
      r = 6371.0
      dlat = (lat2 - lat1) * Math::PI / 180.0
      dlon = (lon2 - lon1) * Math::PI / 180.0
      a =
        Math.sin(dlat / 2) ** 2 +
        Math.cos(lat1 * Math::PI / 180.0) * Math.cos(lat2 * Math::PI / 180.0) *
          Math.sin(dlon / 2) ** 2
      2 * r * Math.asin(Math.sqrt(a))
    end

    def knots_to_kmh(knots)
      return nil unless knots

      (knots.to_f * 1.852).round(1)
    end
  end
end
