# frozen_string_literal: true

module Transit
  # Sidebar layer search: bus poles plus non-stop places — Google landmarks
  # with a Maps key, otherwise OSM places (see Itinerary::OsmPlaceSearch).
  class LayerPlaceSearch
    PLACE_LIMIT = 5
    DUPLICATE_METERS = 40.0
    EARTH_RADIUS_M = 6_371_000.0

    def initialize(query:, city_id: nil, bus_root: nil, geocoder: nil, configured: nil, osm_searcher: nil)
      @query = query.to_s
      @city_id = city_id
      @bus_root = bus_root
      @geocoder = geocoder || Transit::Itinerary::Geocoder.method(:search)
      @configured = configured.nil? ? GoogleMaps.configured? : configured
      @osm_searcher = osm_searcher
    end

    def call
      stops = BusStopSearch.new(query: @query, city_id: @city_id, bus_root: @bus_root).call
      { stops: stops, places: places_for(stops) }
    end

    private

    def places_for(stops)
      return [] unless BusStopSearch.ready?(BusStopSearch.normalize(@query))

      hits = @configured ? Array(@geocoder.call(@query, limit: PLACE_LIMIT)) : osm_hits
      places = hits.filter_map { |hit| serialize_place(hit, stops) }
      return places if places.any? || !@configured

      osm_hits.filter_map { |hit| serialize_place(hit, stops) }
    rescue StandardError
      []
    end

    # Real OSM search only outside tests; tests inject osm_searcher.
    def osm_hits
      searcher = @osm_searcher || (Rails.env.test? ? nil : Transit::Itinerary::OsmPlaceSearch.method(:search))
      return [] unless searcher

      Array(searcher.call(@query, limit: PLACE_LIMIT))
    end

    def serialize_place(hit, stops)
      lat = hit["lat"].to_f
      lon = hit["lon"].to_f
      name = hit["name"].to_s.presence || @query
      return if near_duplicate_stop?(stops, name, lat, lon)

      {
        "name" => name,
        "label" => name,
        "lat" => lat,
        "lon" => lon,
        "city" => hit["admin"].presence,
        "kind" => "place",
        "place_id" => hit["place_id"].presence
      }.compact
    end

    def near_duplicate_stop?(stops, name, lat, lon)
      needle = BusStopSearch.normalize(name)
      stops.any? do |stop|
        next false unless meters_between(lat, lon, stop["lat"].to_f, stop["lon"].to_f) <= DUPLICATE_METERS

        stop_name = BusStopSearch.normalize(stop["name"])
        label = BusStopSearch.normalize(stop["label"])
        stop_name.include?(needle) || needle.include?(stop_name) ||
          (label.present? && (label.include?(needle) || needle.include?(label)))
      end
    end

    def meters_between(lat1, lon1, lat2, lon2)
      d_lat = (lat2 - lat1) * Math::PI / 180.0
      d_lon = (lon2 - lon1) * Math::PI / 180.0
      a = Math.sin(d_lat / 2)**2 +
        Math.cos(lat1 * Math::PI / 180.0) * Math.cos(lat2 * Math::PI / 180.0) *
          Math.sin(d_lon / 2)**2
      2 * EARTH_RADIUS_M * Math.asin(Math.sqrt(a))
    end
  end
end
