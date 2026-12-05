# frozen_string_literal: true

require "json"

module Transit
  module Itinerary
    # One connected TRA track network, stitched from the per-line GeoJSON files.
    #
    # A through train is filed under a single route (臺北→花蓮 under 臺東線),
    # so clipping that route's own shape fails and the ride used to fall back
    # to a straight chord between its stops. Routing along the stitched
    # network draws the same ride as one continuous track instead.
    module TraTrack
      GLOB = "public/geojson/tra/*.geojson"
      JOIN_METERS = 25.0
      SNAP_METERS = 400.0
      CELL = 0.0004
      DETOUR_LIMIT = 3.0
      MIN_DETOUR_SLACK = 3_000.0
      MAX_POINTS = 2_400

      Network = Struct.new(:coords, :edges, :grid, keyword_init: true)

      @mutex = Mutex.new
      @pair_cache = {}

      class << self
        # [[lat, lon], ...] along the rails through every stop in order, or
        # nil when a stop is off the network or the route would detour.
        def path(stops)
          points = Array(stops).map { |stop| [ stop["lat"].to_f, stop["lon"].to_f ] }
          return nil if points.length < 2

          net = network
          return nil if net.coords.empty?

          nodes = points.map { |lat, lon| snap(net, lat, lon) }
          return nil if nodes.any?(&:nil?)

          line = []
          nodes.each_cons(2).with_index do |(from, to), index|
            leg = from == to ? [ from ] : leg_nodes(net, from, to)
            return nil if leg.nil?

            chord = meters(points[index], points[index + 1])
            return nil if chord > 0 && node_length(net, leg) > chord * DETOUR_LIMIT + MIN_DETOUR_SLACK

            line.concat(line.empty? ? leg : leg.drop(1))
          end
          result = line.map { |node| net.coords[node] }
          result = thin(result)
          result.length >= 2 ? result : nil
        end

        def reset!
          @mutex.synchronize do
            @network = nil
            @pair_cache = {}
          end
        end

        private

        def network
          @network || @mutex.synchronize { @network ||= build }
        end

        def build
          coords = []
          line_of = []
          edges = Hash.new { |hash, key| hash[key] = [] }
          Dir[Rails.root.join(GLOB).to_s].sort.each_with_index do |file, line_id|
            data = JSON.parse(File.read(file))
            Array(data["features"]).each do |feature|
              next unless feature.dig("properties", "feature_type").to_s == "route"

              geometry = feature["geometry"] || {}
              lines = geometry["type"] == "MultiLineString" ? geometry["coordinates"] : [ geometry["coordinates"] ]
              Array(lines).each do |line|
                previous = nil
                Array(line).each do |lon, lat|
                  next unless lon && lat

                  coords << [ lat.to_f, lon.to_f ]
                  line_of << line_id
                  node = coords.length - 1
                  if previous
                    weight = meters(coords[previous], coords[node])
                    edges[previous] << [ node, weight ]
                    edges[node] << [ previous, weight ]
                  end
                  previous = node
                end
              end
            end
          end

          grid = Hash.new { |hash, key| hash[key] = [] }
          coords.each_with_index { |(lat, lon), node| grid[cell(lat, lon)] << node }
          # Lines meet at junction stations: join vertices of different lines
          # that sit on the same spot.
          coords.each_with_index do |(lat, lon), node|
            near(grid, lat, lon, 1).each do |other|
              next if other <= node || line_of[other] == line_of[node]

              distance = meters(coords[node], coords[other])
              next if distance > JOIN_METERS

              edges[node] << [ other, distance ]
              edges[other] << [ node, distance ]
            end
          end
          Network.new(coords:, edges:, grid:)
        rescue JSON::ParserError, Errno::ENOENT
          Network.new(coords: [], edges: {}, grid: {})
        end

        def cell(lat, lon)
          [ (lat / CELL).floor, (lon / CELL).floor ]
        end

        def near(grid, lat, lon, rings)
          row, col = cell(lat, lon)
          found = []
          (-rings..rings).each do |dr|
            (-rings..rings).each { |dc| found.concat(grid.fetch([ row + dr, col + dc ], [])) }
          end
          found
        end

        def snap(net, lat, lon)
          [ 1, 3, 8 ].each do |rings|
            candidates = near(net.grid, lat, lon, rings)
            next if candidates.empty?

            best = candidates.min_by { |node| meters([ lat, lon ], net.coords[node]) }
            return best if meters([ lat, lon ], net.coords[best]) <= SNAP_METERS
          end
          nil
        end

        def leg_nodes(net, from, to)
          key = [ from, to ]
          cached = @pair_cache[key]
          return cached unless cached.nil?

          @pair_cache[key] = dijkstra(net, from, to) || false
          @pair_cache[key] || nil
        end

        def node_length(net, nodes)
          nodes.each_cons(2).sum { |a, b| meters(net.coords[a], net.coords[b]) }
        end

        def dijkstra(net, from, to)
          dist = { from => 0.0 }
          prev = {}
          heap = [ [ 0.0, from ] ]
          until heap.empty?
            cost, node = heap_pop(heap)
            next if cost > dist[node]
            break if node == to

            net.edges[node].each do |neighbor, weight|
              candidate = cost + weight
              next if dist[neighbor] && dist[neighbor] <= candidate

              dist[neighbor] = candidate
              prev[neighbor] = node
              heap_push(heap, [ candidate, neighbor ])
            end
          end
          return nil unless dist.key?(to)

          nodes = [ to ]
          nodes << prev[nodes.last] while prev.key?(nodes.last)
          nodes.reverse
        end

        def heap_push(heap, item)
          heap << item
          index = heap.length - 1
          while index.positive?
            parent = (index - 1) / 2
            break if heap[parent][0] <= heap[index][0]

            heap[parent], heap[index] = heap[index], heap[parent]
            index = parent
          end
        end

        def heap_pop(heap)
          top = heap.first
          last = heap.pop
          return top if heap.empty?

          heap[0] = last
          index = 0
          loop do
            left = index * 2 + 1
            right = left + 1
            smallest = index
            smallest = left if left < heap.length && heap[left][0] < heap[smallest][0]
            smallest = right if right < heap.length && heap[right][0] < heap[smallest][0]
            break if smallest == index

            heap[smallest], heap[index] = heap[index], heap[smallest]
            index = smallest
          end
          top
        end

        def thin(points)
          return points if points.length <= MAX_POINTS

          step = (points.length / MAX_POINTS.to_f).ceil
          points.each_with_index.filter_map { |point, index| point if (index % step).zero? || index == points.length - 1 }
        end

        def meters(a, b)
          Geometry.meters(a[0], a[1], b[0], b[1])
        end
      end
    end
  end
end
