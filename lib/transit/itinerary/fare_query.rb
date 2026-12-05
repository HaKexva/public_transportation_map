# frozen_string_literal: true

module Transit
  module Itinerary
    # Fare lookup for planned itineraries, shown next to the route query.
    #
    # Only modes with structured fare data in this repo get a number:
    # walking is free and bus fares come from the TDX RouteFare snapshot
    # via BusRouteDetailsQuery. Metro / rail / HSR / ferry / flight /
    # YouBike have no fare table here, so they stay without a fare
    # (never an invented estimate). Bus fares are ranges, not exact
    # amounts: the snapshot compacts OD/Stage matrices to their adult
    # min/max and section fares are per-section, so totals are
    # adult min–max across legs and must be read as "about".
    class FareQuery
      def self.call(itineraries, details_query: nil)
        new(details_query:).attach_all!(itineraries)
      end

      def initialize(details_query: nil)
        @details_query = details_query || ->(route_id) { Transit::BusRouteDetailsQuery.new(route_id:).call }
        @cache = {}
      end

      def attach_all!(itineraries)
        Array(itineraries).each { |itinerary| attach!(itinerary) }
        itineraries
      end

      def attach!(itinerary)
        ranges = []
        unknown = false
        Array(itinerary["legs"]).each do |leg|
          fare = fare_for(leg)
          leg["fare"] = fare if fare
          range = fare_range(fare)
          if range
            ranges << range
          elsif fare.nil? && leg["kind"] == "ride"
            # A ride leg without fare data makes the total unknowable,
            # but later legs can still show their own fare.
            unknown = true
          end
        end
        itinerary["fare_total"] = total(ranges) if !unknown && ranges.any?
        itinerary
      end

      private

      def fare_for(leg)
        return taxi_fare(leg) if leg["shuttle"]
        return { "kind" => "free", "adult" => 0 } if leg["kind"] == "walk"
        return nil unless leg["kind"] == "ride" && leg["mode"].to_s == "bus"

        route_id = leg["route_id"].to_s
        return nil if route_id.blank?

        details = @cache.fetch(route_id) { @cache[route_id] = safe_details(route_id) }
        bus_fare(details&.dig(:fare) || details&.dig("fare"))
      rescue StandardError => e
        Rails.logger.warn("[FareQuery] #{e.class}: #{e.message.to_s.truncate(160)}")
        nil
      end

      # A shuttle / taxi hop: metered estimate from the road distance.
      def taxi_fare(leg)
        meters = leg["path_meters"].to_f
        if meters <= 0 && leg["from"] && leg["to"]
          meters = Geometry.meters(leg["from"]["lat"], leg["from"]["lon"], leg["to"]["lat"], leg["to"]["lon"]) * Geometry::RIDE_FACTOR
        end
        TaxiFare.estimate(meters:, depart_at: leg["board_at"])
      end

      def safe_details(route_id)
        @details_query.call(route_id)
      rescue StandardError
        nil
      end

      def bus_fare(fare)
        return nil unless fare.is_a?(Hash)

        return { "kind" => "free", "adult" => 0 } if truthy?(fare[:free] || fare["free"])

        pricing = (fare[:pricing] || fare["pricing"]).to_s
        case pricing
        when "section"
          section_fare(fare)
        when "od", "stage"
          range_fare(fare)
        end
      end

      def section_fare(fare)
        prices = Array(fare[:prices] || fare["prices"]).map do |price|
          {
            "fare_class" => (price[:fare_class] || price["fare_class"]).to_s,
            "payment" => (price[:payment] || price["payment"]).to_s.presence,
            "price" => (price[:price] || price["price"]).to_i
          }.compact
        end
        adult = prices.find { |price| price["fare_class"] == "adult" && price["payment"] == "cash" }&.dig("price") ||
          prices.find { |price| price["fare_class"] == "adult" }&.dig("price")
        return nil if adult.nil?

        zones = Array(fare[:buffer_zones] || fare["buffer_zones"])
        per_direction = zones.group_by { |zone| (zone[:direction] || zone["direction"]).to_i }.values.map(&:size).max.to_i
        max_sections = [ per_direction + 1, 1 ].max
        {
          "kind" => "section",
          "adult" => adult,
          "adult_max" => adult * max_sections,
          "max_sections" => max_sections,
          "prices" => prices
        }
      end

      def range_fare(fare)
        range = fare[:adult_range] || fare["adult_range"]
        return nil unless range.is_a?(Array) && range.length == 2

        min, max = range.map(&:to_i)
        return nil if min <= 0 && max <= 0

        { "kind" => "range", "adult_min" => min, "adult_max" => max }
      end

      def fare_range(fare)
        return nil unless fare.is_a?(Hash)

        case fare["kind"]
        when "free" then [ 0, 0 ]
        when "section" then [ fare["adult"].to_i, fare["adult_max"].to_i ]
        when "range" then [ fare["adult_min"].to_i, fare["adult_max"].to_i ]
        end
      end

      def total(ranges)
        min = ranges.sum(&:first)
        max = ranges.sum(&:last)
        { "adult_min" => min, "adult_max" => max, "exact" => min == max }
      end

      def truthy?(value)
        value == true || value.to_s == "1"
      end
    end
  end
end
