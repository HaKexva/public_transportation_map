# frozen_string_literal: true

require "json"

module Transit
  # lat/lon → county + township/district (e.g. 嘉義市 西區) from a simplified
  # MOI township boundary file (config/town_boundaries.json, ~30 m tolerance).
  # Offline, so bus stop search results can show the district without a
  # reverse-geocoding call per stop.
  module TownLookup
    PATH = Rails.root.join("config/town_boundaries.json")
    # Simplification can leave coastal / border gaps; accept a vertex this close.
    NEAREST_DEGREES = 0.004
    COUNTY_RENAMES = { "桃園縣" => "桃園市" }.freeze

    Town = Data.define(:county, :name, :bbox, :polygons) do
      def label = "#{county}#{name}"
    end

    module_function

    def find(lat, lon)
      lat = Float(lat, exception: false)
      lon = Float(lon, exception: false)
      return unless lat && lon

      candidates = towns.select { |town| inside_bbox?(town.bbox, lon, lat) }
      candidates.find { |town| town.polygons.any? { |poly| in_polygon?(poly, lon, lat) } } ||
        nearest(lon, lat)
    end

    def label(lat, lon)
      find(lat, lon)&.label
    end

    def towns
      @towns ||= begin
        rows = JSON.parse(PATH.read)
        rows.map do |row|
          Town.new(
            county: COUNTY_RENAMES.fetch(row["county"], row["county"]),
            name: current_name(row),
            bbox: row["bbox"],
            polygons: row["polygons"]
          )
        end
      end
    end

    # The 2011 source predates Taoyuan's 2014 upgrade: every 桃園縣 township
    # is a 區 now (桃園市 → 桃園區, 楊梅市 → 楊梅區 …).
    def current_name(row)
      return row["town"] unless row["county"] == "桃園縣"

      "#{row["town"][0..-2]}區"
    end

    def reset!
      @towns = nil
    end

    def inside_bbox?(bbox, lon, lat, pad = 0.0)
      lon >= bbox[0] - pad && lon <= bbox[2] + pad && lat >= bbox[1] - pad && lat <= bbox[3] + pad
    end

    # polygon = [outer_ring, *holes]; ring = [[lon, lat], ...]
    def in_polygon?(polygon, lon, lat)
      return false unless ring_contains?(polygon.first, lon, lat)

      polygon.drop(1).none? { |hole| ring_contains?(hole, lon, lat) }
    end

    def ring_contains?(ring, lon, lat)
      inside = false
      j = ring.length - 1
      ring.each_with_index do |(xi, yi), i|
        xj, yj = ring[j]
        if (yi > lat) != (yj > lat) && lon < ((xj - xi) * (lat - yi) / (yj - yi)) + xi
          inside = !inside
        end
        j = i
      end
      inside
    end

    def nearest(lon, lat)
      best = nil
      best_distance = NEAREST_DEGREES
      towns.each do |town|
        next unless inside_bbox?(town.bbox, lon, lat, NEAREST_DEGREES)

        town.polygons.each do |polygon|
          polygon.first.each do |x, y|
            distance = Math.hypot(x - lon, y - lat)
            next unless distance < best_distance

            best = town
            best_distance = distance
          end
        end
      end
      best
    end
  end
end
