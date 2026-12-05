# frozen_string_literal: true

module Transit
  module Itinerary
    # Fixed metered taxi fare for a shuttle / taxi hop (distance only).
    #
    # Taxi fares are set per county / city and there is no open feed for
    # them, so this uses the 臺北市 meter (the one most riders know) for
    # every hop: flag fall 85 NTD covers the first 1.25 km, then 5 NTD per
    # 200 m, plus a 20 NTD night surcharge from 23:00 to 06:00. No traffic
    # pad — one price from the road distance.
    module TaxiFare
      FLAG_FALL = 85
      FLAG_FALL_METERS = 1_250
      STEP_METERS = 200
      STEP_FARE = 5
      NIGHT_SURCHARGE = 20
      NIGHT_HOURS = (23..23).to_a + (0..5).to_a

      module_function

      # => { "kind" => "range", "taxi" => true, "adult_min", "adult_max", "meters" }
      # adult_min == adult_max (fixed); kept as a range shape for fare totals.
      def estimate(meters:, depart_at: nil)
        meters = meters.to_f
        return nil unless meters.positive?

        amount = FLAG_FALL + (([ meters - FLAG_FALL_METERS, 0 ].max / STEP_METERS).ceil * STEP_FARE)
        amount += NIGHT_SURCHARGE if night?(depart_at)
        {
          "kind" => "range",
          "taxi" => true,
          "adult_min" => amount,
          "adult_max" => amount,
          "meters" => meters.round
        }
      end

      def night?(time)
        time = parse(time)
        time ? NIGHT_HOURS.include?(time.hour) : false
      end

      def parse(time)
        return time if time.respond_to?(:hour)
        return nil if time.blank?

        Time.zone.parse(time.to_s)
      rescue ArgumentError
        nil
      end
    end
  end
end
