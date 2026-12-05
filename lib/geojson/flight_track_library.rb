# frozen_string_literal: true

require "fileutils"
require "json"

module Geojson
  # Observed domestic flight tracks, one JSON file per route slug under
  # lib/geojson/flight_tracks/ (committed — they are what FlightCatalog draws
  # instead of a great-circle chord). Samples are the real paths aircraft flew,
  # collected by Transit::FlightTrackLearner from Flightradar24 + OpenSky.
  #
  # A sample is "complete" once it leaves the origin airport and reaches the
  # destination. In-flight tracks are kept as partial samples and refreshed on
  # each pass until the flight lands. The standard track for a route is the
  # medoid of its complete samples, so a holding pattern or weather detour in
  # one flight does not become the line on the map.
  module FlightTrackLibrary
    ROOT = Rails.root.join("lib/geojson/flight_tracks")

    ORIGIN_RADIUS_M = 8_000.0 # first fix must be this close to the origin
    # OpenSky rarely hears aircraft low on final, so the last fix of a landed
    # flight is often ~10 km short of the runway. 30 km was too generous: a
    # track that stopped 20 km out over the sea was still "complete", and
    # pinning it to the airport drew a hook past the airport.
    DESTINATION_RADIUS_M = 15_000.0
    # Reception holes (the Strait is ~100 km of nothing for OpenSky) become a
    # straight chord; longer than this is not a track worth keeping.
    MAX_GAP_M = 150_000.0
    SIMPLIFY_TOLERANCE_M = 300.0
    MAX_COMPLETE_SAMPLES = 12
    PARTIAL_MAX_AGE = 2.days
    COMPARE_SAMPLES = 40
    EARTH_RADIUS_M = 6_371_000.0
    # A holding pattern: ≥ ~one full turn inside a small patch. One such sample
    # must not become the drawn route when it is the only complete flight.
    HOLD_TURN_DEG = 400.0
    HOLD_SPAN_M = 25_000.0
    HOLD_MIN_POINTS = 8

    module_function

    # points: [[lon, lat], ...] in the order flown. direction is relative to the
    # catalog route ("forward" = from → to). Returns :complete, :partial or :rejected.
    def record!(slug:, direction:, key:, flight:, points:, observed_on: Date.current, root: ROOT)
      route = Transit::FlightScheduleCatalog.fetch(slug)
      return :rejected unless route && %w[forward reverse].include?(direction.to_s)

      origin, destination = endpoints(route, direction)
      coords = clean(points)
      return :rejected if coords.length < 3
      return :rejected if distance_m(coords.first, origin) > ORIGIN_RADIUS_M
      return :rejected if max_gap_m(coords) > MAX_GAP_M
      return :rejected if holding_pattern?(coords)

      complete = distance_m(coords.last, destination) <= DESTINATION_RADIUS_M
      sample = {
        "key" => key.to_s,
        "flight" => flight.to_s,
        "direction" => direction.to_s,
        "complete" => complete,
        "observed_on" => observed_on.to_s,
        "points" => simplify(coords).map { |lon, lat| [ lon.round(4), lat.round(4) ] }
      }

      payload = read(slug, root:)
      samples = payload["samples"]
      existing = samples.find { |entry| entry["key"] == sample["key"] }
      # A finished sample never reverts to partial; a longer partial replaces a shorter one.
      return (existing["complete"] ? :complete : :partial) if existing && existing["complete"] && !complete

      samples.reject! { |entry| entry["key"] == sample["key"] }
      samples << sample
      write(slug, prune(samples), root:)
      complete ? :complete : :partial
    end

    # Standard track for a route, oriented from → to and pinned to the airports,
    # as [[lon, lat], ...]. nil until at least one flight has been recorded in full.
    def track_for(slug, root: ROOT)
      route = Transit::FlightScheduleCatalog.fetch(slug)
      return nil unless route

      tracks = read(slug, root:)["samples"].filter_map do |sample|
        next unless sample["complete"]

        points = sample["points"]
        next if holding_pattern?(points)

        sample["direction"] == "reverse" ? points.reverse : points
      end
      return nil if tracks.empty?

      best = medoid(tracks)
      from = airport_coord(route[:from])
      to = airport_coord(route[:to])
      [ from ] + trim_tail(best, to)[1...-1] + [ to ]
    end

    # True when this aircraft already has an unfinished sample for the route
    # today, i.e. there is nothing new to learn until it nears the destination.
    def pending?(slug:, direction:, icao24:, observed_on: Date.current, root: ROOT)
      read(slug, root:)["samples"].any? do |sample|
        !sample["complete"] &&
          sample["direction"] == direction.to_s &&
          sample["observed_on"] == observed_on.to_s &&
          sample["key"].to_s.start_with?("#{icao24}-")
      end
    end

    def status(slug, root: ROOT)
      samples = read(slug, root:)["samples"]
      {
        complete: samples.count { |sample| sample["complete"] },
        partial: samples.count { |sample| !sample["complete"] }
      }
    end

    def read(slug, root: ROOT)
      path = root.join("#{slug}.json")
      return { "slug" => slug.to_s, "samples" => [] } unless path.exist?

      payload = JSON.parse(path.read)
      payload["samples"] = Array(payload["samples"])
      # Completeness is derived from the points, not trusted from disk, so a
      # change to the radii applies to samples recorded earlier too.
      route = Transit::FlightScheduleCatalog.fetch(slug)
      payload["samples"].each { |sample| sample["complete"] = complete_sample?(route, sample) } if route
      payload
    rescue JSON::ParserError
      { "slug" => slug.to_s, "samples" => [] }
    end

    def complete_sample?(route, sample)
      points = Array(sample["points"])
      return false if points.length < 3

      destination = endpoints(route, sample["direction"]).last
      distance_m(points.last, destination) <= DESTINATION_RADIUS_M
    end

    def write(slug, samples, root: ROOT)
      FileUtils.mkdir_p(root)
      payload = { "slug" => slug.to_s, "samples" => samples }
      root.join("#{slug}.json").write(JSON.pretty_generate(payload) + "\n")
    end

    def prune(samples)
      cutoff = (Date.current - PARTIAL_MAX_AGE.in_days.to_i).to_s
      complete, partial = samples.partition { |sample| sample["complete"] }
      partial.reject! { |sample| sample["observed_on"].to_s < cutoff }
      complete = complete.sort_by { |sample| sample["observed_on"].to_s }.last(MAX_COMPLETE_SAMPLES)
      complete + partial
    end

    def endpoints(route, direction)
      from = airport_coord(route[:from])
      to = airport_coord(route[:to])
      direction.to_s == "reverse" ? [ to, from ] : [ from, to ]
    end

    def airport_coord(code)
      airport = Transit::FlightScheduleCatalog.airport(code)
      [ airport[:lon].to_f, airport[:lat].to_f ]
    end

    # Drop non-finite fixes and consecutive duplicates.
    def clean(points)
      Array(points).filter_map { |point|
        lon = Float(point[0], exception: false)
        lat = Float(point[1], exception: false)
        [ lon, lat ] if lon && lat
      }.chunk_while { |a, b| a == b }.map(&:first)
    end

    def max_gap_m(coords)
      coords.each_cons(2).map { |a, b| distance_m(a, b) }.max || 0.0
    end

    # True when the track turns roughly a full circle (or more) while staying
    # inside a ~25 km patch — typical ATC hold / weather orbit, not a route.
    def holding_pattern?(coords)
      points = Array(coords)
      return false if points.length < HOLD_MIN_POINTS

      (0...(points.length - HOLD_MIN_POINTS + 1)).any? do |start|
        ((start + HOLD_MIN_POINTS - 1)...points.length).any? do |finish|
          window = points[start..finish]
          next false if window_span_m(window) > HOLD_SPAN_M

          cumulative_abs_turn_deg(window) >= HOLD_TURN_DEG
        end
      end
    end

    def window_span_m(points)
      lons = points.map { |point| point[0] }
      lats = points.map { |point| point[1] }
      distance_m([ lons.min, lats.min ], [ lons.max, lats.max ])
    end

    def cumulative_abs_turn_deg(points)
      return 0.0 if points.length < 3

      points.each_cons(3).sum do |a, b, c|
        ab = bearing_rad(a, b)
        bc = bearing_rad(b, c)
        delta = (bc - ab + Math::PI) % (2 * Math::PI) - Math::PI
        delta.abs * 180.0 / Math::PI
      end
    end

    def bearing_rad(a, b)
      lat1 = a[1] * Math::PI / 180.0
      lat2 = b[1] * Math::PI / 180.0
      dlon = (b[0] - a[0]) * Math::PI / 180.0
      y = Math.sin(dlon) * Math.cos(lat2)
      x = Math.cos(lat1) * Math.sin(lat2) - Math.sin(lat1) * Math.cos(lat2) * Math.cos(dlon)
      Math.atan2(y, x)
    end

    # Drop fixes past the closest approach to the destination: OpenSky can
    # keep hearing an aircraft after it has passed the airport's latitude,
    # and pinning those fixes to the airport draws a hook back over itself.
    def trim_tail(track, destination)
      distances = track.map { |point| distance_m(point, destination) }
      closest = distances.index(distances.min) || track.length - 1
      track[0..closest]
    end

    # Sample whose mean distance to all other samples is smallest.
    def medoid(tracks)
      return tracks.first if tracks.length <= 2

      resampled = tracks.map { |track| resample(track, COMPARE_SAMPLES) }
      scores = resampled.each_with_index.map do |a, i|
        resampled.each_with_index.sum { |b, j| i == j ? 0.0 : mean_distance_m(a, b) }
      end
      tracks[scores.each_with_index.min.last]
    end

    def mean_distance_m(a, b)
      a.zip(b).sum { |p, q| distance_m(p, q) } / a.length
    end

    # n points evenly spaced by distance along the track.
    def resample(track, count)
      lengths = [ 0.0 ]
      track.each_cons(2) { |a, b| lengths << lengths.last + distance_m(a, b) }
      total = lengths.last
      return Array.new(count) { track.first } if total <= 0

      segment = 0
      Array.new(count) do |index|
        target = total * index / (count - 1)
        segment += 1 while segment < track.length - 2 && lengths[segment + 1] < target
        span = lengths[segment + 1] - lengths[segment]
        fraction = span.positive? ? (target - lengths[segment]) / span : 0.0
        a = track[segment]
        b = track[segment + 1]
        [ a[0] + (b[0] - a[0]) * fraction, a[1] + (b[1] - a[1]) * fraction ]
      end
    end

    # Douglas–Peucker in a local metric projection.
    def simplify(coords, tolerance: SIMPLIFY_TOLERANCE_M)
      return coords if coords.length < 3

      keep = Array.new(coords.length, false)
      keep[0] = keep[-1] = true
      stack = [ [ 0, coords.length - 1 ] ]
      until stack.empty?
        first, last = stack.pop
        worst = 0.0
        index = nil
        ((first + 1)...last).each do |i|
          d = point_to_segment_m(coords[i], coords[first], coords[last])
          if d > worst
            worst = d
            index = i
          end
        end
        next unless index && worst > tolerance

        keep[index] = true
        stack << [ first, index ] << [ index, last ]
      end
      coords.each_with_index.filter_map { |point, i| point if keep[i] }
    end

    def point_to_segment_m(point, a, b)
      lat0 = a[1] * Math::PI / 180.0
      scale = Math.cos(lat0)
      to_xy = ->(p) { [ p[0] * Math::PI / 180.0 * scale * EARTH_RADIUS_M, p[1] * Math::PI / 180.0 * EARTH_RADIUS_M ] }
      px, py = to_xy.call(point)
      ax, ay = to_xy.call(a)
      bx, by = to_xy.call(b)
      dx = bx - ax
      dy = by - ay
      len2 = dx * dx + dy * dy
      return Math.hypot(px - ax, py - ay) if len2.zero?

      t = (((px - ax) * dx + (py - ay) * dy) / len2).clamp(0.0, 1.0)
      Math.hypot(px - (ax + t * dx), py - (ay + t * dy))
    end

    def distance_m(a, b)
      lat1 = a[1] * Math::PI / 180.0
      lat2 = b[1] * Math::PI / 180.0
      dlat = lat2 - lat1
      dlon = (b[0] - a[0]) * Math::PI / 180.0
      h = Math.sin(dlat / 2)**2 + Math.cos(lat1) * Math.cos(lat2) * Math.sin(dlon / 2)**2
      2 * EARTH_RADIUS_M * Math.asin(Math.sqrt(h))
    end
  end
end
