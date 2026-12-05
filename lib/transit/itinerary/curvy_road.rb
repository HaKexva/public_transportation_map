# frozen_string_literal: true

module Transit
  module Itinerary
    # Winding stretches of a road ride (mountain passes, hairpins) where
    # passengers are likely to get carsick.
    #
    # Works on the drawn geometry alone: the path is resampled at a fixed
    # spacing, every heading change is summed (one-off junction corners are
    # capped so a city grid does not look like a mountain road), and a stretch
    # that keeps turning faster than TURN_DEG_PER_KM for long enough is flagged.
    module CurvyRoad
      MODES = %w[bus shuttle taxi car].freeze
      SAMPLE_METERS = 30.0
      CORNER_CAP_DEG = 50.0
      WINDOW_SAMPLES = 40 # 1.2 km
      TURN_DEG_PER_KM = 330.0
      MIN_STRETCH_METERS = 1_500.0
      MERGE_GAP_METERS = 900.0
      MAX_STRETCHES = 4

      module_function

      # [{ "from_km", "to_km", "km", "turns_per_km", "geometry" }] for a ride
      # leg, or [] when the road is not winding.
      def stretches(geometry)
        line = resample(Array(geometry))
        return [] if line.length < WINDOW_SAMPLES + 2

        turns = turn_angles(line)
        flags = flagged(turns)
        runs = runs_from(flags)
        runs = merge_runs(runs)
        runs.filter_map { |first, last| stretch_for(line, turns, first, last) }
            .select { |stretch| stretch["km"] * 1000 >= MIN_STRETCH_METERS }
            .max_by(MAX_STRETCHES) { |stretch| stretch["km"] }
            .sort_by { |stretch| stretch["from_km"] }
      end

      def resample(points)
        pts = points.select { |p| p.is_a?(Array) && p.length >= 2 }
        return [] if pts.length < 2

        out = [ pts.first ]
        carry = 0.0
        pts.each_cons(2) do |a, b|
          length = Geometry.meters(a[0], a[1], b[0], b[1])
          next if length.zero?

          position = SAMPLE_METERS - carry
          while position <= length
            ratio = position / length
            out << [ a[0] + (b[0] - a[0]) * ratio, a[1] + (b[1] - a[1]) * ratio ]
            position += SAMPLE_METERS
          end
          carry = (carry + length) % SAMPLE_METERS
        end
        out << pts.last if out.last != pts.last
        out
      end

      # Absolute heading change at every interior sample, corners capped.
      def turn_angles(line)
        headings = line.each_cons(2).map { |a, b| heading(a, b) }
        headings.each_cons(2).map do |h1, h2|
          delta = (h2 - h1).abs % 360
          delta = 360 - delta if delta > 180
          [ delta, CORNER_CAP_DEG ].min
        end
      end

      def heading(a, b)
        dy = b[0] - a[0]
        dx = (b[1] - a[1]) * Math.cos(((a[0] + b[0]) / 2) * Math::PI / 180)
        Math.atan2(dx, dy) * 180 / Math::PI
      end

      # true where the 1.2 km window around a sample turns faster than a
      # mountain-road threshold.
      def flagged(turns)
        threshold = TURN_DEG_PER_KM * (WINDOW_SAMPLES * SAMPLE_METERS / 1000.0)
        flags = Array.new(turns.length, false)
        sum = turns.first(WINDOW_SAMPLES).sum
        (0..(turns.length - WINDOW_SAMPLES)).each do |start|
          sum = turns[start, WINDOW_SAMPLES].sum if start.zero?
          if sum >= threshold
            (start...(start + WINDOW_SAMPLES)).each { |i| flags[i] = true }
          end
          sum += turns[start + WINDOW_SAMPLES].to_f - turns[start]
        end
        flags
      end

      def runs_from(flags)
        runs = []
        start = nil
        flags.each_with_index do |flag, index|
          if flag
            start ||= index
          elsif start
            runs << [ start, index - 1 ]
            start = nil
          end
        end
        runs << [ start, flags.length - 1 ] if start
        runs
      end

      def merge_runs(runs)
        gap = (MERGE_GAP_METERS / SAMPLE_METERS).ceil
        runs.each_with_object([]) do |run, merged|
          if merged.any? && run[0] - merged.last[1] <= gap
            merged.last[1] = run[1]
          else
            merged << run.dup
          end
        end
      end

      def stretch_for(line, turns, first, last)
        # turns[i] is the corner at line[i + 1]
        from = first
        to = [ last + 2, line.length - 1 ].min
        meters = (to - from) * SAMPLE_METERS
        return nil if meters <= 0

        total_turn = turns[first..last].sum
        {
          "from_km" => (from * SAMPLE_METERS / 1000.0).round(1),
          "to_km" => (to * SAMPLE_METERS / 1000.0).round(1),
          "km" => (meters / 1000.0).round(1),
          "turns_per_km" => (total_turn / (meters / 1000.0)).round,
          "geometry" => line[from..to].each_slice(2).map(&:first).map { |lat, lon| [ lat.round(5), lon.round(5) ] }
        }
      end
    end
  end
end
