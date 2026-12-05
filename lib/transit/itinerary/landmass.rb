# frozen_string_literal: true

module Transit
  module Itinerary
    # Which island (or the main island) a coordinate sits on. A taxi or a
    # hike never crosses the sea, so the router only joins places that share a
    # landmass; crossings must go through a ferry or flight in the graph.
    module Landmass
      MAIN = :main

      # [id, south, north, west, east] — loose boxes around each offshore island.
      ISLANDS = [
        [ :kinmen, 24.38, 24.56, 118.20, 118.52 ],
        [ :nangan_beigan, 26.10, 26.30, 119.90, 120.12 ],
        [ :juguang, 25.93, 26.02, 119.90, 120.00 ],
        [ :dongyin, 26.30, 26.42, 120.42, 120.54 ],
        [ :wuqiu, 24.95, 25.02, 119.43, 119.52 ],
        [ :penghu, 23.42, 23.82, 119.30, 119.75 ],
        [ :wangan, 23.30, 23.42, 119.45, 119.60 ],
        [ :cimei, 23.15, 23.26, 119.38, 119.48 ],
        [ :orchid, 21.90, 22.10, 121.45, 121.65 ],
        [ :green, 22.62, 22.72, 121.45, 121.55 ],
        [ :xiaoliuqiu, 22.30, 22.38, 120.33, 120.41 ],
        [ :guishan, 24.82, 24.88, 121.90, 122.00 ],
        [ :pengjia, 25.58, 25.65, 122.04, 122.10 ],
        [ :dongsha, 20.60, 20.80, 116.60, 116.80 ],
        [ :taiping, 10.30, 10.45, 114.30, 114.42 ]
      ].freeze

      module_function

      def of(lat, lon)
        lat = lat.to_f
        lon = lon.to_f
        ISLANDS.each do |id, south, north, west, east|
          return id if lat.between?(south, north) && lon.between?(west, east)
        end
        MAIN
      end

      def same?(a, b)
        of(a["lat"], a["lon"]) == of(b["lat"], b["lon"])
      end
    end
  end
end
