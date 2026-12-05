# frozen_string_literal: true

module Transit
  module Itinerary
    module Geometry
      EARTH_M = 6_371_000.0
      WALK_METERS_PER_MIN = 80.0
      WALK_FACTOR = 1.3
      RIDE_FACTOR = 1.25
      ACCESS_METERS = 800
      TRANSFER_METERS = 400
      SAME_PLACE_METERS = 30
      CELL_METERS = 200.0
      CELL_DEG = CELL_METERS / 111_320.0
      RIDE_METERS_PER_MIN = {
        "bus" => 300,
        "metro" => 530,
        "rail" => 800,
        "hsr" => 2500,
        "ferry" => 350,
        "flight" => 8_000
      }.freeze
      # Keep almost every original vertex — only thin extreme TRA trunks.
      MAX_CLIP_POINTS = 4_000
      ROUTE_FEATURE_TYPES = %w[route express_route].freeze

      module_function

      def meters(lat1, lon1, lat2, lon2)
        phi1 = lat1.to_f * Math::PI / 180
        phi2 = lat2.to_f * Math::PI / 180
        dphi = (lat2.to_f - lat1.to_f) * Math::PI / 180
        dlambda = (lon2.to_f - lon1.to_f) * Math::PI / 180
        a = Math.sin(dphi / 2)**2 + Math.cos(phi1) * Math.cos(phi2) * Math.sin(dlambda / 2)**2
        2 * EARTH_M * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a))
      end

      def walk_minutes(distance_m)
        return 0 if distance_m < SAME_PLACE_METERS

        [ (distance_m * WALK_FACTOR / WALK_METERS_PER_MIN).ceil, 1 ].max
      end

      def ride_minutes(lat1, lon1, lat2, lon2, mode)
        distance_m = meters(lat1, lon1, lat2, lon2) * RIDE_FACTOR
        speed = RIDE_METERS_PER_MIN.fetch(mode.to_s, 300)
        [ (distance_m / speed).ceil, 1 ].max
      end

      def cell_index(lat, lon)
        [ (lat.to_f / CELL_DEG).floor, (lon.to_f / CELL_DEG).floor ]
      end

      def normalize(text)
        BusStopSearch.normalize(text)
      end

      # Slice the published route LineString between two stops (optionally guided
      # by intermediate stop coordinates so outbound vs inbound is unambiguous).
      # Returns [[lat, lon], ...] or nil when the file has no usable track.
      def clip_geojson(path, from_lat, from_lon, to_lat, to_lon, via: [])
        return nil if path.blank?

        file = resolve_geojson_path(path)
        return nil unless file

        waypoints = [
          [ from_lon.to_f, from_lat.to_f ],
          *normalize_vias(via),
          [ to_lon.to_f, to_lat.to_f ]
        ]

        best = nil
        best_score = nil
        lines_for(file).each do |line|
          hits = waypoints.map { |lon, lat| project_on_line(line, lon, lat) }
          next if hits.any?(&:nil?)

          score = clip_score(hits)
          next if best_score && score >= best_score

          slice = slice_line(line, hits.first, hits.last)
          next if slice.nil? || slice.length < 2

          best_score = score
          best = slice
        end
        return nil if best.nil?

        thin_latlngs(best)
      end

      def lines_for(file)
        @lines ||= {}
        stamp = file.mtime.to_f
        cached = @lines[file.to_s]
        return cached[:lines] if cached && cached[:stamp] == stamp && cached[:version] == 2

        data = JSON.parse(File.read(file))
        lines = []
        Array(data["features"]).each do |feature|
          next unless route_feature?(feature)

          geometry = feature["geometry"] || {}
          if geometry["type"] == "LineString"
            lines << geometry["coordinates"] if geometry["coordinates"].is_a?(Array)
          elsif geometry["type"] == "MultiLineString"
            Array(geometry["coordinates"]).each { |line| lines << line if line.is_a?(Array) }
          end
        end
        @lines[file.to_s] = { stamp:, lines:, version: 2 }
        lines
      rescue JSON::ParserError, Errno::ENOENT
        []
      end

      def nearest_vertex(line, lon, lat)
        best = nil
        line.each_with_index do |point, index|
          next unless point.is_a?(Array) && point.length >= 2

          distance = meters(lat, lon, point[1], point[0])
          best = { index:, distance: } if best.nil? || distance < best[:distance]
        end
        best
      end

      # Existing file for a route-shape path, or nil. Lookups are memoized so
      # a search does not stat the same shapefile once per leg and profile.
      def resolve_geojson_path(path)
        raw = path.to_s
        @resolved_paths ||= {}
        cached = @resolved_paths[raw]
        return cached[:file] if cached && Process.clock_gettime(Process::CLOCK_MONOTONIC) - cached[:at] < 30

        absolute = Pathname(raw)
        file = if absolute.absolute? && absolute.exist?
          absolute
        elsif raw.start_with?("/")
          Rails.root.join("public#{raw}")
        else
          Rails.root.join(raw)
        end
        file = nil unless file.exist?
        @resolved_paths[raw] = { file:, at: Process.clock_gettime(Process::CLOCK_MONOTONIC) }
        file
      end
      private_class_method :resolve_geojson_path

      def normalize_vias(via)
        Array(via).filter_map do |point|
          if point.is_a?(Hash)
            lon = point["lon"] || point[:lon] || point["lng"] || point[:lng]
            lat = point["lat"] || point[:lat]
            next unless lon && lat

            [ lon.to_f, lat.to_f ]
          elsif point.is_a?(Array) && point.length >= 2
            # Prefer [lon, lat] GeoJSON order when values look like Taiwan.
            a, b = point[0].to_f, point[1].to_f
            if a.abs <= 90 && b.abs > 90
              [ b, a ]
            else
              [ a, b ]
            end
          end
        end
      end
      private_class_method :normalize_vias

      def route_feature?(feature)
        type = feature.dig("properties", "feature_type").to_s
        return false if type == "depot_spur"
        return true if type.blank?

        ROUTE_FEATURE_TYPES.include?(type)
      end
      private_class_method :route_feature?

      def project_on_line(line, lon, lat)
        best = nil
        along = 0.0
        line.each_cons(2).with_index do |(start, finish), seg_i|
          next unless start.is_a?(Array) && finish.is_a?(Array) && start.length >= 2 && finish.length >= 2

          projected_lon, projected_lat, distance, t = project_on_segment(lon, lat, start, finish)
          seg_len = planar_meters(start[0], start[1], finish[0], finish[1])
          candidate = {
            seg_i:,
            t:,
            lon: projected_lon,
            lat: projected_lat,
            along: along + (t * seg_len),
            dist: distance
          }
          best = candidate if best.nil? || distance < best[:dist]
          along += seg_len
        end
        best
      end
      private_class_method :project_on_line

      def project_on_segment(lon, lat, start_coord, end_coord)
        start_lon, start_lat = start_coord
        end_lon, end_lat = end_coord
        delta_lon = end_lon - start_lon
        delta_lat = end_lat - start_lat

        t = if delta_lon.zero? && delta_lat.zero?
          0.0
        else
          raw = ((lon - start_lon) * delta_lon + (lat - start_lat) * delta_lat) /
            (delta_lon * delta_lon + delta_lat * delta_lat)
          [ [ raw, 0.0 ].max, 1.0 ].min
        end

        projected_lon = start_lon + (t * delta_lon)
        projected_lat = start_lat + (t * delta_lat)
        distance = planar_meters(lon, lat, projected_lon, projected_lat)
        [ projected_lon, projected_lat, distance, t ]
      end
      private_class_method :project_on_segment

      def planar_meters(lon_a, lat_a, lon_b, lat_b)
        lat_mid_rad = ((lat_a + lat_b) / 2.0) * Math::PI / 180.0
        delta_lat = (lat_b - lat_a) * 111_320.0
        delta_lon = (lon_b - lon_a) * 111_320.0 * Math.cos(lat_mid_rad)
        Math.sqrt((delta_lat * delta_lat) + (delta_lon * delta_lon))
      end
      private_class_method :planar_meters

      def clip_score(hits)
        from_hit = hits.first
        to_hit = hits.last
        lo, hi = [ from_hit[:along], to_hit[:along] ].minmax
        span = [ hi - lo, 1.0 ].max
        off_route = hits.sum { |hit| hit[:dist] }
        outside = hits[1...-1].sum do |hit|
          next 0.0 if hit[:along] >= lo && hit[:along] <= hi

          [ lo - hit[:along], hit[:along] - hi ].max
        end
        # Prefer the line where endpoints + vias sit on-track and vias fall between ends.
        off_route + (outside * 2.0) + (span * 0.0001)
      end
      private_class_method :clip_score

      def slice_line(line, from_hit, to_hit)
        reverse = from_hit[:along] > to_hit[:along]
        start_hit, end_hit = reverse ? [ to_hit, from_hit ] : [ from_hit, to_hit ]

        coords = []
        coords << [ start_hit[:lon], start_hit[:lat] ]
        if start_hit[:seg_i] == end_hit[:seg_i]
          coords << [ end_hit[:lon], end_hit[:lat] ]
        else
          ((start_hit[:seg_i] + 1)..end_hit[:seg_i]).each do |index|
            point = line[index]
            coords << point if point.is_a?(Array) && point.length >= 2
          end
          coords << [ end_hit[:lon], end_hit[:lat] ]
        end
        coords.reverse! if reverse

        deduped = []
        coords.each do |point|
          next if deduped.last && near_equal?(deduped.last, point)

          deduped << point
        end
        return nil if deduped.length < 2

        deduped.map { |lon, lat| [ lat, lon ] }
      end
      private_class_method :slice_line

      def near_equal?(left, right)
        (left[0] - right[0]).abs < 1e-9 && (left[1] - right[1]).abs < 1e-9
      end
      private_class_method :near_equal?

      def thin_latlngs(points)
        return points if points.length <= MAX_CLIP_POINTS

        step = (points.length / MAX_CLIP_POINTS.to_f).ceil
        points.each_with_index.filter_map do |point, index|
          point if (index % step).zero? || index == points.length - 1
        end
      end
      private_class_method :thin_latlngs
    end
  end
end
