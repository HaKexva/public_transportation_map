# frozen_string_literal: true

module Transit
  module Itinerary
    # Walk → YouBike → walk between two nearby stations, using the live
    # snapshot: the pickup station needs a bike, the drop-off needs an empty dock.
    module BikeRoute
      ACCESS_METERS = 800
      CANDIDATES = 8
      MIN_RIDE_METERS = 500
      MAX_RIDE_METERS = 8_000
      BIKE_METERS_PER_MIN = 250.0
      BIKE_FACTOR = 1.25
      PICKUP_MINUTES = 1
      DROP_MINUTES = 1

      module_function

      # Returns a hash with :start, :finish (station hashes), :walk_in,
      # :ride_minutes, :walk_out (minutes), or nil when no pair works.
      def plan(origin:, destination:, stations:)
        pickups = stations.select { |station| station[:open] && station[:bikes].to_i.positive? }
        drops = stations.select { |station| station[:open] && droppable?(station) }
        starts = YoubikeFeed.near(pickups, origin["lat"].to_f, origin["lon"].to_f, radius_m: ACCESS_METERS, limit: CANDIDATES)
        finishes = YoubikeFeed.near(drops, destination["lat"].to_f, destination["lon"].to_f, radius_m: ACCESS_METERS, limit: CANDIDATES)

        best = nil
        starts.each do |start, walk_in_m|
          finishes.each do |finish, walk_out_m|
            next if start[:id] == finish[:id]

            ride_m = YoubikeFeed.distance_m(start[:lat], start[:lng], finish[:lat], finish[:lng])
            next if ride_m < MIN_RIDE_METERS || ride_m > MAX_RIDE_METERS

            candidate = {
              start: start,
              finish: finish,
              walk_in: Geometry.walk_minutes(walk_in_m),
              walk_out: Geometry.walk_minutes(walk_out_m),
              ride_minutes: ride_minutes(ride_m)
            }
            best = candidate if best.nil? || total(candidate) < total(best)
          end
        end
        best
      end

      def ride_minutes(distance_m)
        (distance_m * BIKE_FACTOR / BIKE_METERS_PER_MIN).ceil + PICKUP_MINUTES + DROP_MINUTES
      end

      def total(candidate)
        candidate[:walk_in] + candidate[:ride_minutes] + candidate[:walk_out]
      end

      # Moovo is dockless (geofence return); open stations always accept returns.
      def droppable?(station)
        return true if station[:dockless]

        station[:docks].to_i.positive?
      end
    end
  end
end
