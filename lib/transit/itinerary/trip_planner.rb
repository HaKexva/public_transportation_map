# frozen_string_literal: true

module Transit
  module Itinerary
    # A trip through three or more places: origin, any number of stops in
    # between, destination. Each hop is planned with the regular Router; the
    # next hop leaves after the rider has arrived (on the hop's selected
    # itinerary) and stayed for the time asked at that place.
    class TripPlanner
      # Origin + up to 8 vias + destination.
      MAX_VIAS = 8
      MAX_STOPS = MAX_VIAS + 2
      MAX_STAY_MINUTES = 12 * 60
      DEFAULT_STAY_MINUTES = 30

      Stop = Struct.new(:place, :stay_minutes, keyword_init: true)

      # stops: array of { place: <resolved place>, stay_minutes: Integer }.
      # stay_minutes of the first and last stop are ignored.
      def initialize(graph, stops:, depart_at:, modes: nil, allow_taxi: false, router_class: Router)
        @graph = graph
        @stops = stops
        @depart_at = depart_at
        @modes = modes
        @allow_taxi = allow_taxi
        @router_class = router_class
      end

      def self.clamp_stay(value)
        return DEFAULT_STAY_MINUTES if value.nil? || value.to_s.strip.empty?

        value.to_i.clamp(0, MAX_STAY_MINUTES)
      end

      def call
        places = snap_schools(@stops.map(&:place))
        clock = @depart_at
        legs = []
        failed = nil

        (places.length - 1).times do |index|
          leg = plan_leg(index, places[index], places[index + 1], clock)
          selected = leg["itineraries"][leg["selected"]]
          legs << leg
          if selected.nil?
            failed = index
            break
          end

          stay = index + 1 < places.length - 1 ? @stops[index + 1].stay_minutes.to_i : 0
          leg["stay_minutes"] = stay if stay.positive?
          clock = Time.zone.parse(selected["arrive_at"]) + stay.minutes
        end

        summary(legs, failed)
      end

      private

      # Each school is snapped to a gate once, facing the previous stop (the
      # one the rider comes from) — the first stop faces the second.
      def snap_schools(places)
        places.each_with_index.map do |place, index|
          toward = places[index.zero? ? 1 : index - 1]
          SchoolGate.snap(place, toward:)
        end
      end

      def plan_leg(index, from, to, depart_at)
        router = @router_class.new(@graph, origin: from, destination: to, depart_at:, modes: @modes,
                                          allow_taxi: @allow_taxi)
        itineraries = router.call
        FareQuery.call(itineraries)
        FareBreakdown.attach_totals(itineraries)
        corridor = Corridor.call(itineraries)
        selected = corridor["default_option"]
        selected = 0 unless selected.is_a?(Integer) && itineraries[selected]
        {
          "index" => index,
          "from" => place_slice(from),
          "to" => place_slice(to),
          "depart_at" => itineraries[selected]&.dig("depart_at") || depart_at.iso8601,
          "arrive_at" => itineraries[selected]&.dig("arrive_at"),
          "itineraries" => itineraries,
          "corridor" => corridor,
          "selected" => selected,
          "notice" => router.notice
        }
      end

      def place_slice(place)
        place.slice("name", "lat", "lon", "gate", "campus")
      end

      def summary(legs, failed)
        arrived = legs.last && legs.last["arrive_at"]
        total = arrived ? ((Time.zone.parse(arrived) - @depart_at) / 60).round : nil
        stays = legs.sum { |leg| leg["stay_minutes"].to_i }
        {
          "legs" => legs,
          "depart_at" => legs.first&.dig("depart_at"),
          "arrive_at" => failed ? nil : arrived,
          "total_minutes" => failed ? nil : total,
          "stay_minutes" => stays,
          "failed_leg" => failed
        }
      end
    end
  end
end
