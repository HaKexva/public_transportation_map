# frozen_string_literal: true

require "json"

module Transit
  # Keyless 大臺北 ETA (GetEstimateTime.gz) — same blob host as live GPS.
  # Taipei / New Taipei bus positions already come from here; arrivals should too,
  # so the UI never claims "could not load" while buses are moving on the map.
  module BusBlobEta
    FILE = "GetEstimateTime.gz"
    CACHE_TTL = 45.seconds
    STALE_TTL = 10.minutes

    # EstimateTime: seconds remaining, or -1/-2/-3/-4 status codes.
    STATUS_FROM_CODE = {
      -1 => 1, # 尚未發車
      -2 => 2, # 交管不停靠
      -3 => 3, # 末班已過
      -4 => 4  # 今日未營運
    }.freeze

    module_function

    def enabled?(city_id)
      BusFleet::BLOB_FEEDS.key?(city_id.to_s)
    end

    def rows(city_id, blob_fetcher: nil)
      feed = BusFleet::BLOB_FEEDS[city_id.to_s]
      return { rows: [], stale: false, error: nil } unless feed

      result = StaleCache.fetch("bus_eta/blob/#{city_id}/v1", expires_in: CACHE_TTL, stale_for: STALE_TTL) do
        payload = JSON.parse(fetch(feed, blob_fetcher))
        Array(payload["BusInfo"])
      rescue TdxClient::Error, JSON::ParserError, SocketError, Timeout::Error, SystemCallError, Zlib::Error
        raise
      rescue StandardError => e
        # BusFleet.blob raises RuntimeError on HTTP failures.
        raise SocketError, e.message
      end
      { rows: result.value, stale: result.stale?, error: result.error }
    end

    def stop_uid(city_id, stop_id)
      prefix = city_id.to_s == "NewTaipei" ? "NWT" : "TPE"
      "#{prefix}#{stop_id}"
    end

    def numeric_stop_id(stop_uid)
      stop_uid.to_s.sub(/\A(?:TPE|NWT)/i, "")
    end

    # Shape a blob row like TDX EstimatedTimeOfArrival so existing serializers work.
    def to_tdx_row(bus, city_id:, route_name: nil, route_uid: nil)
      raw = bus["EstimateTime"]
      code = raw.to_i
      status = STATUS_FROM_CODE.fetch(code, 0)
      seconds = STATUS_FROM_CODE.key?(code) ? nil : [ code, 0 ].max
      direction = case bus["GoBack"].to_s
      when "0" then 0
      when "1" then 1
      end

      {
        "StopUID" => stop_uid(city_id, bus["StopID"]),
        "StopID" => bus["StopID"].to_s,
        "RouteID" => bus["RouteID"].to_s,
        "RouteUID" => route_uid.presence || bus["RouteID"].to_s,
        "RouteName" => { "Zh_tw" => route_name.presence || bus["RouteID"].to_s },
        "Direction" => direction,
        "EstimateTime" => seconds,
        "StopStatus" => status
      }.compact
    end

    def fetch(feed, blob_fetcher)
      return blob_fetcher.call(feed, FILE) if blob_fetcher

      BusFleet.blob(feed, FILE)
    end
  end
end
