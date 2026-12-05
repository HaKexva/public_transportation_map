# frozen_string_literal: true

require "json"
require "net/http"

module Transit
  # Keyless Kaohsiung city-bus live positions via the public ibus GraphQL API
  # (https://ibus.tbkc.gov.tw/ibus/graphql) — used when TDX is unavailable.
  class KaohsiungIbusClient
    ENDPOINT = URI("https://ibus.tbkc.gov.tw/ibus/graphql")
    OPEN_TIMEOUT = 4
    READ_TIMEOUT = 8
    ROUTES_TTL = 6.hours
    BUSES_TTL = 30.seconds
    STALE_TTL = 5.minutes

    ROUTES_QUERY = <<~GQL.freeze
      query($lang: String!) {
        routes(lang: $lang) {
          edges { node { id name } }
        }
      }
    GQL

    BUSES_QUERY = <<~GQL.freeze
      query($routeId: Int!, $lang: String!) {
        route(xno: $routeId, lang: $lang) {
          buses { edges { goBack node { id lat lon } } }
        }
      }
    GQL

    def initialize(http_starter: nil)
      @http_starter = http_starter
    end

    # Returns { rows:, stale: } where each row is
    # { plate:, lat:, lng:, direction:, route_name:, tdx_route_id: }.
    def positions_for_names(route_names)
      names = Array(route_names).map { |name| normalize_name(name) }.reject(&:blank?).uniq
      return { rows: [], stale: false } if names.empty?

      catalog = route_catalog
      return { rows: [], stale: false } if catalog.blank?

      wanted = names.filter_map do |name|
        xno = catalog[name]
        [ xno, name ] if xno
      end.uniq(&:first)
      return { rows: [], stale: false } if wanted.empty?

      stale = false
      rows = wanted.flat_map do |xno, name|
        feed = buses_for(xno)
        stale ||= feed[:stale]
        Array(feed[:rows]).map { |row| row.merge(route_name: name, tdx_route_id: "ibus:#{xno}") }
      end

      { rows: rows, stale: stale }
    rescue StandardError => error
      Rails.logger.warn("[KaohsiungIbusClient] #{error.class}: #{error.message}")
      { rows: [], stale: false, error: error.message }
    end

    private

    def route_catalog
      result = StaleCache.fetch("bus_live/kaohsiung_ibus/routes/v1", expires_in: ROUTES_TTL, stale_for: STALE_TTL) do
        payload = graphql(ROUTES_QUERY, lang: "zh")
        Array(payload.dig("data", "routes", "edges")).each_with_object({}) do |edge, map|
          node = edge["node"] || {}
          id = node["id"].to_i
          name = normalize_name(node["name"])
          next if id <= 0 || name.blank?

          map[name] ||= id
        end
      end
      result.value || {}
    end

    def buses_for(xno)
      result = StaleCache.fetch("bus_live/kaohsiung_ibus/buses/#{xno}/v1", expires_in: BUSES_TTL, stale_for: STALE_TTL) do
        payload = graphql(BUSES_QUERY, routeId: xno.to_i, lang: "zh")
        Array(payload.dig("data", "route", "buses", "edges")).filter_map do |edge|
          node = edge["node"] || {}
          plate = node["id"].to_s.strip
          lat = node["lat"].presence&.to_f
          lng = (node["lon"] || node["lng"]).presence&.to_f
          next if plate.blank? || plate == "-1"
          next unless lat && lng && lat != 0.0 && lng != 0.0

          {
            plate: plate,
            lat: lat,
            lng: lng,
            direction: direction_label(edge["goBack"])
          }
        end
      end
      { rows: result.value || [], stale: result.stale? }
    end

    def graphql(query, **variables)
      body = { query: query, variables: variables }.to_json
      response = post_json(body)
      raise Timeout::Error, "ibus HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      JSON.parse(response.body)
    end

    def post_json(body)
      return @http_starter.call(body) if @http_starter

      Net::HTTP.start(
        ENDPOINT.host,
        ENDPOINT.port,
        use_ssl: ENDPOINT.scheme == "https",
        open_timeout: OPEN_TIMEOUT,
        read_timeout: READ_TIMEOUT
      ) do |http|
        request = Net::HTTP::Post.new(ENDPOINT)
        request["Content-Type"] = "application/json"
        request["Accept"] = "application/json"
        request.body = body
        http.request(request)
      end
    end

    def normalize_name(value)
      value.to_s.unicode_normalize(:nfc).gsub(/\s+/, "").presence
    end

    def direction_label(value)
      case value.to_s
      when "0", "go", "GO" then "outbound"
      when "1", "back", "BACK" then "inbound"
      else value.presence
      end
    end
  end
end
