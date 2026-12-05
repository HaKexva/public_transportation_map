# frozen_string_literal: true

module Transit
  # Live domestic aircraft for visible flight routes (near wall-clock "now" only).
  # Positions come from Flightradar24's public radar feed, matched to catalog city pairs.
  class FlightLivePositionQuery
    CLOCK_ZONE = ActiveSupport::TimeZone["Taipei"]
    NEAR_NOW_SECONDS = LiveVehicleOverlay::NEAR_NOW_SECONDS

    AIRLINE_BY_CODE = FlightScheduleCatalog::AIRLINES.each_with_object({}) do |(key, airline), out|
      out[airline[:code].to_s.upcase] = key.to_s
    end.freeze

    ROUTE_BY_PAIR = FlightScheduleCatalog::ROUTE_DEFS.each_with_object({}) do |(slug, route), out|
      airline = route[:airline].to_s
      from = route[:from].to_s.downcase
      to = route[:to].to_s.downcase
      out[[ airline, from, to ]] = { slug: slug.to_s, direction: "forward", route: route }
      out[[ airline, to, from ]] = { slug: slug.to_s, direction: "reverse", route: route }
    end.freeze

    # Catalog route for a Flightradar24 row: { slug:, direction:, route: } or nil.
    # Shared with FlightTrackLearner so live matching and track learning agree.
    def self.match_route(row)
      airline_key = airline_key_for(row)
      origin = row[:origin].to_s.downcase.presence
      destination = row[:destination].to_s.downcase.presence
      return nil unless airline_key && origin && destination

      ROUTE_BY_PAIR[[ airline_key, origin, destination ]]
    end

    def self.airline_key_for(row)
      code = row[:flight].to_s.split("-", 2).first.to_s.upcase
      return AIRLINE_BY_CODE[code] if AIRLINE_BY_CODE.key?(code)

      # Fall back to ICAO callsign prefix (MDA / UIA / DAO).
      callsign = row[:callsign].to_s.upcase
      Flightradar24Feed::AIRLINE_ICAO.each do |iata, icao|
        return AIRLINE_BY_CODE[iata] if callsign.start_with?(icao)
      end
      nil
    end

    def initialize(at:, route_ids:, feed: nil)
      @at = at.in_time_zone(CLOCK_ZONE)
      @route_ids = Array(route_ids).map(&:to_s).reject(&:blank?).uniq
      @feed = feed
      @meta = { gps: false, flight_gps: false, stale: false, applied: false }
    end

    attr_reader :meta

    def call
      return [] if @route_ids.empty?
      return [] unless near_now?
      return [] unless wanted_slugs.any?

      result = feed_result
      @meta[:stale] = true if result.stale?

      vehicles = Array(result.aircraft).filter_map { |row| serialize(row) }
      if vehicles.any?
        @meta[:gps] = true
        @meta[:flight_gps] = true
        @meta[:applied] = true
      end
      vehicles
    rescue StandardError => e
      Rails.logger.warn("[FlightLivePositionQuery] #{e.class}: #{e.message}")
      []
    end

    def near_now?
      (@at - CLOCK_ZONE.now).abs <= NEAR_NOW_SECONDS
    end

    private

    def wanted_slugs
      @wanted_slugs ||= @route_ids.select { |id| FlightScheduleCatalog.fetch(id) }
    end

    def feed_result
      return @feed.call if @feed.respond_to?(:call)

      Flightradar24Feed.call
    end

    def serialize(row)
      match = match_route(row)
      return nil unless match
      return nil unless wanted_slugs.include?(match[:slug])

      route = match[:route]
      airline = FlightScheduleCatalog.airline(route[:airline]) || {}
      origin = row[:origin].to_s.upcase
      destination = row[:destination].to_s.upcase
      flight = row[:flight].presence || row[:callsign].presence || row[:id].to_s
      dest_airport = FlightScheduleCatalog.airport(destination.downcase) ||
        FlightScheduleCatalog.airport(match[:direction] == "forward" ? route[:to] : route[:from])

      {
        id: "flight:#{match[:slug]}:#{row[:id]}",
        train_number: flight,
        label: flight,
        route_id: match[:slug],
        system_id: "flight",
        color: airline[:color] || FlightScheduleCatalog::COLOR,
        lat: row[:lat],
        lng: row[:lng],
        progress: 0.0,
        delay_seconds: 0,
        status: row[:on_ground] ? "stopped" : "on_time",
        destination_name: dest_airport&.dig(:name) || destination,
        from_station_ref: origin.presence,
        to_station_ref: destination.presence,
        from_station_name: FlightScheduleCatalog.airport(origin.downcase)&.dig(:name),
        to_station_name: dest_airport&.dig(:name),
        position_source: "flightradar24",
        delay_source: "flightradar24",
        direction: match[:direction],
        azimuth: row[:azimuth],
        speed_kmh: knots_to_kmh(row[:speed_kt]),
        altitude_ft: row[:altitude_ft],
        service_kind: "through"
      }
    end

    def match_route(row)
      self.class.match_route(row)
    end

    def knots_to_kmh(knots)
      return nil unless knots
      (knots.to_f * 1.852).round(1)
    end
  end
end
