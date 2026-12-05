# frozen_string_literal: true

require "json"
require "net/http"
require "zlib"
require "set"

module Transit
  # Live bus GPS for visible map layers (near wall-clock "now" only).
  # 大臺北 uses the keyless GetBusData blob; Kaohsiung falls back to the public
  # ibus GraphQL API; other cities use TDX RealTimeByFrequency when configured.
  class BusLivePositionQuery
    CLOCK_ZONE = ActiveSupport::TimeZone["Taipei"]
    NEAR_NOW_SECONDS = LiveVehicleOverlay::NEAR_NOW_SECONDS
    CACHE_TTL = 30.seconds
    STALE_TTL = 5.minutes
    BLOB_BASE = BusFleet::BLOB_BASE
    BLOB_FEEDS = BusFleet::BLOB_FEEDS

    def initialize(at:, route_ids:, client: nil, routes: nil, route_index: nil, blob_fetcher: nil, ibus_client: nil)
      @at = at.in_time_zone(CLOCK_ZONE)
      @route_ids = Array(route_ids).map(&:to_s).reject(&:blank?).uniq
      @client = client
      @routes = routes
      @route_index = route_index
      @blob_fetcher = blob_fetcher
      @ibus_client = ibus_client
      @meta = { gps: false, bus_gps: false, stale: false, applied: false }
    end

    attr_reader :meta

    def call
      return [] if @route_ids.empty?
      return [] unless near_now?

      routes_by_id = bus_routes_by_id
      return [] if routes_by_id.empty?

      vehicles = []
      routes_by_id.values.group_by { |route| route["city_id"].to_s }.each do |city_id, routes|
        wanted = routes.to_h { |route| [ route["id"].to_s, route ] }
        next if wanted.empty?

        rows = live_rows_for(city_id, wanted)
        next if rows.empty?

        index = route_index_for(city_id)
        targets_by_canonical = targets_by_canonical_id(city_id, wanted, index)

        rows.each do |row|
          next unless row[:lat] && row[:lng]

          Array(targets_for_row(row, wanted, index, targets_by_canonical)).each do |route|
            vehicles << serialize(row, route)
            @meta[:gps] = true
            @meta[:bus_gps] = true
          end
        end
      end

      @meta[:applied] = @meta[:gps]
      vehicles
    rescue TdxClient::Error, StandardError => e
      Rails.logger.warn("[BusLivePositionQuery] #{e.class}: #{e.message}")
      []
    end

    def near_now?
      (@at - CLOCK_ZONE.now).abs <= NEAR_NOW_SECONDS
    end

    private

    def bus_routes_by_id
      source = @routes.nil? ? Array(RouteCatalog.manifest["bus"]) : Array(@routes)
      source.each_with_object({}) do |route, map|
        id = route["id"].to_s
        next unless @route_ids.include?(id)
        next if route["city_id"].blank?

        map[id] = route
      end
    end

    def live_rows_for(city_id, wanted)
      if BLOB_FEEDS.key?(city_id)
        tdx_ids = tdx_ids_for(city_id, wanted.keys)
        return [] if tdx_ids.empty?

        feed = blob_positions(city_id)
        return [] if feed.nil?

        @meta[:stale] = true if feed[:stale]
        return Array(feed[:rows]).select { |row| tdx_ids.include?(row[:tdx_route_id].to_s) }
      end

      if city_id == "Kaohsiung" && !client_configured?
        return kaohsiung_ibus_rows(wanted)
      end

      tdx_ids = tdx_ids_for(city_id, wanted.keys)
      return [] if tdx_ids.empty?

      feed = tdx_positions(city_id, tdx_ids)
      return [] if feed.nil?

      @meta[:stale] = true if feed[:stale]
      Array(feed[:rows]).select { |row| tdx_ids.include?(row[:tdx_route_id].to_s) }
    end

    def kaohsiung_ibus_rows(wanted)
      names = wanted.values.flat_map { |route|
        [ route["ref"], route["name"], *Array(route["merged_refs"]) ]
      }.map { |name| name.to_s.unicode_normalize(:nfc).gsub(/\s+/, "") }.reject(&:blank?).uniq
      feed = ibus.positions_for_names(names)
      @meta[:stale] = true if feed[:stale]
      Array(feed[:rows])
    end

    def route_index_for(city_id)
      @route_index || BusFleet.route_index([ city_id ])
    end

    def tdx_ids_for(city_id, app_route_ids)
      family = BusFleet.sibling_app_ids(city_id, app_route_ids, routes: @routes).to_set
      family = app_route_ids.map(&:to_s).to_set if family.empty?
      route_index_for(city_id).each_with_object(Set.new) do |(tdx_id, app_id), ids|
        ids << tdx_id.to_s if family.include?(app_id.to_s)
      end
    end

    # Canonical fleet-index app id => requested sibling routes that should show its GPS.
    def targets_by_canonical_id(city_id, wanted, index)
      indexed = index.values.map(&:to_s).to_set
      family_ids = BusFleet.sibling_app_ids(city_id, wanted.keys, routes: @routes)
      family_routes = if @routes.nil?
        Array(RouteCatalog.manifest["bus"]).select { |route| family_ids.include?(route["id"].to_s) }
      else
        Array(@routes).select { |route| family_ids.include?(route["id"].to_s) }
      end

      by_ref = family_routes.group_by { |route| route["ref"].to_s }
      wanted.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |(app_id, route), map|
        siblings = by_ref[route["ref"].to_s] || [ route ]
        canonical = siblings.map { |item| item["id"].to_s }.find { |id| indexed.include?(id) }
        canonical ||= app_id if indexed.include?(app_id)
        next unless canonical

        map[canonical] << route unless map[canonical].any? { |item| item["id"].to_s == app_id }
      end
    end

    def targets_for_row(row, wanted, index, targets_by_canonical)
      if (canonical = index[row[:tdx_route_id].to_s])
        return targets_by_canonical[canonical].presence || Array(wanted[canonical])
      end

      # ibus rows are matched by public route name / ref instead of TDX ids.
      name = row[:route_name].to_s
      return [] if name.blank?

      wanted.values.select { |route|
        [ route["ref"], route["name"], *Array(route["merged_refs"]) ]
          .map { |value| value.to_s.unicode_normalize(:nfc).gsub(/\s+/, "") }
          .include?(name)
      }
    end

    def blob_positions(city_id)
      feed = BLOB_FEEDS[city_id]
      result = StaleCache.fetch("bus_live/blob/#{city_id}/v1", expires_in: CACHE_TTL, stale_for: STALE_TTL) do
        payload = JSON.parse(fetch_blob(feed, "GetBusData.gz"))
        Array(payload["BusInfo"]).filter_map { |bus| blob_row(bus) }
      end
      { rows: result.value || [], stale: result.stale? }
    end

    def fetch_blob(feed, file)
      return @blob_fetcher.call(feed, file) if @blob_fetcher

      BusFleet.blob(feed, file)
    end

    def blob_row(bus)
      route_id = bus["RouteID"].to_s
      plate = bus["BusID"].to_s.strip
      return if route_id.blank? || route_id == "0" || plate.blank? || plate == "-1"
      return if bus["DutyStatus"].to_s == "2"

      lat = bus["Latitude"].presence&.to_f
      lng = bus["Longitude"].presence&.to_f
      return unless lat && lng && lat != 0.0 && lng != 0.0

      {
        tdx_route_id: route_id,
        plate: plate,
        lat: lat,
        lng: lng,
        direction: direction_label(bus["GoBack"]),
        azimuth: sane_azimuth(bus["Azimuth"]),
        speed: bus["Speed"].presence&.to_f
      }
    end

    def tdx_positions(city_id, tdx_ids)
      city = Geojson::BusCatalog.find(city_id)
      return nil unless city
      return nil unless client_configured?

      result = StaleCache.fetch(
        [ "bus_live/tdx", city_id, tdx_ids.to_a.sort.hash, "v1" ],
        expires_in: CACHE_TTL,
        stale_for: STALE_TTL
      ) do
        query = {
          "$select" => "PlateNumb,RouteID,SubRouteID,Direction,DutyStatus,BusPosition,Speed,Azimuth",
          "$filter" => odata_id_filter(tdx_ids),
          "$format" => "JSON"
        }
        ResponseDecoder.list(tdx.get_json(BusFleet.tdx_path("RealTimeByFrequency", city), query: query))
          .filter_map { |row| tdx_row(row) }
      end
      { rows: result.value || [], stale: result.stale? }
    end

    def odata_id_filter(tdx_ids)
      # Prefer SubRouteID; also accept RouteID for feeds that only fill that field.
      clauses = tdx_ids.take(40).flat_map do |id|
        escaped = id.to_s.gsub("'", "''")
        [
          "SubRouteID eq '#{escaped}'",
          "RouteID eq '#{escaped}'"
        ]
      end
      clauses.join(" or ")
    end

    def tdx_row(row)
      plate = row["PlateNumb"].to_s.strip
      return if plate.blank? || plate == "-1"
      return if row["DutyStatus"].to_i == 2

      point = row["BusPosition"] || {}
      lat = (point["PositionLat"] || point["lat"]).presence&.to_f
      lng = (point["PositionLon"] || point["lon"]).presence&.to_f
      return unless lat && lng && lat != 0.0 && lng != 0.0

      tdx_route_id = row["SubRouteID"].presence || row["RouteID"].presence
      return if tdx_route_id.blank?

      {
        tdx_route_id: tdx_route_id.to_s,
        plate: plate,
        lat: lat,
        lng: lng,
        direction: direction_label(row["Direction"]),
        azimuth: sane_azimuth(row["Azimuth"]),
        speed: row["Speed"].presence&.to_f
      }
    end

    def serialize(row, route)
      plate = row[:plate]
      {
        id: "bus:#{route['id']}:#{plate}",
        soft_id: "bus:#{plate}",
        train_number: plate,
        label: plate,
        route_id: route["id"],
        system_id: "bus",
        color: route["color"],
        lat: row[:lat],
        lng: row[:lng],
        progress: 0.0,
        delay_seconds: 0,
        status: "on_time",
        destination_name: route["name"],
        position_source: "tdx_gps",
        delay_source: "tdx_gps",
        direction: row[:direction],
        azimuth: row[:azimuth],
        speed_kmh: row[:speed],
        service_kind: "through"
      }
    end

    def direction_label(value)
      case value.to_s
      when "0" then "outbound"
      when "1" then "inbound"
      else value.presence
      end
    end

    def sane_azimuth(value)
      deg = value.presence&.to_f
      return nil unless deg && deg >= 0 && deg < 360

      deg
    end

    def client_configured?
      (@client || TdxClient).configured?
    end

    def tdx
      @tdx ||= @client || TdxClient.new
    end

    def ibus
      @ibus_client ||= KaohsiungIbusClient.new
    end
  end
end
