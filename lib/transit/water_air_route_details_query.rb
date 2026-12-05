# frozen_string_literal: true

module Transit
  # Schedule / operator details for ferry and domestic flight routes.
  # Sourced from the local catalogs (not TDX).
  class WaterAirRouteDetailsQuery
    CALENDAR_LABELS = {
      "daily" => { zh: "每日", en: "Daily" },
      # Ferry catalog uses "weekday"; flight boards use dow_12345 — same label.
      "weekday" => { zh: "平日", en: "Weekdays" },
      "dow_12345" => { zh: "平日", en: "Weekdays" },
      "weekend" => { zh: "週末", en: "Weekends" },
      "dow_67" => { zh: "週末", en: "Weekends" }
    }.freeze

    DAY_NAMES_ZH = %w[一 二 三 四 五 六 日].freeze
    DAY_NAMES_EN = %w[Mon Tue Wed Thu Fri Sat Sun].freeze

    DIRECTION_LABELS = {
      "forward" => { zh: "去程", en: "Outbound" },
      "reverse" => { zh: "回程", en: "Inbound" },
      "both" => { zh: "雙向", en: "Both ways" }
    }.freeze

    def initialize(route_id:)
      @route_id = route_id.to_s.strip
    end

    def call
      return { error: "missing_route" } if @route_id.blank?

      if (ferry = FerryScheduleCatalog.fetch(@route_id))
        return serialize_ferry(ferry)
      end
      if (flight = FlightScheduleCatalog.fetch(@route_id))
        return serialize_flight(flight)
      end

      { error: "unknown_route" }
    end

    private

    def serialize_ferry(entry)
      {
        route_id: @route_id,
        mode: "ferry",
        operator: entry[:operator],
        operator_en: entry[:operator_en],
        source: entry[:source],
        headways: Array(entry[:headways]).map { |row| serialize_headway(row) },
        trips: Array(entry[:trips]).map { |row| serialize_trip(row) }
      }.compact
    end

    def serialize_flight(entry)
      airline = FlightScheduleCatalog.airline(entry[:airline]) || {}
      {
        route_id: @route_id,
        mode: "flight",
        operator: airline[:name] || entry[:name],
        operator_en: airline[:name_en],
        airline_code: airline[:code],
        source: entry[:source],
        headways: [],
        trips: Array(entry[:trips]).map { |row| serialize_trip(row) }
      }.compact
    end

    def serialize_headway(row)
      ride = Array(row[:ride]).map(&:to_i)
      {
        calendar: row[:calendar].to_s,
        calendar_label: calendar_label(row[:calendar]),
        direction: row[:direction].to_s,
        direction_label: direction_label(row[:direction]),
        start: row[:start].to_s,
        end: row[:end].to_s,
        every: row[:every].to_i,
        ride_minutes: ride.length <= 1 ? ride.first.to_i : nil,
        ride_minutes_legs: ride.length > 1 ? ride : nil
      }.compact
    end

    def serialize_trip(row)
      times = Array(row[:times]).map(&:to_s)
      dep = times[0]
      arr = times[1]
      calendar = calendar_label(row[:calendar])
      flight = row[:flight].presence
      {
        calendar: row[:calendar].to_s,
        calendar_label: calendar,
        direction: row[:direction].to_s,
        direction_label: direction_label(row[:direction]),
        dep: dep,
        arr: arr,
        dep_compact: compact_clock(dep),
        arr_compact: compact_clock(arr),
        times: times,
        flight: flight,
        line_zh: flight_schedule_line(flight, dep, arr, calendar&.dig(:zh)),
        line_en: flight_schedule_line(flight, dep, arr, calendar&.dig(:en))
      }.compact
    end

    def compact_clock(value)
      value.to_s.gsub(":", "")
    end

    # e.g. "B7-8721 1015->1120 每日"
    def flight_schedule_line(flight, dep, arr, calendar_text)
      parts = [
        flight.presence,
        [ compact_clock(dep), compact_clock(arr) ].reject(&:blank?).join("->").presence,
        calendar_text.presence
      ].compact
      parts.join(" ").presence
    end

    def calendar_label(code)
      entry = CALENDAR_LABELS[code.to_s]
      return entry if entry

      if code.to_s.start_with?("dow_")
        day_nums = code.to_s.delete_prefix("dow_").chars.map(&:to_i)
        zh_days = day_nums.map { |d| DAY_NAMES_ZH[d - 1] }
        en_days = day_nums.map { |d| DAY_NAMES_EN[d - 1] }
        if day_nums.length == 1
          return { zh: "僅週#{zh_days.first}", en: "#{en_days.first} only" }
        end

        return { zh: "週#{zh_days.join}", en: en_days.join("/") }
      end

      { zh: code.to_s, en: code.to_s }
    end

    def direction_label(code)
      DIRECTION_LABELS[code.to_s] || { zh: code.to_s, en: code.to_s }
    end
  end
end
