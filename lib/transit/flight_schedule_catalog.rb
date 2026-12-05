# frozen_string_literal: true

require "csv"

module Transit
  # Domestic flights for itinerary RAPTOR and the map flight layer.
  # Each route belongs to one operator: 華信, 立榮 and 德安 fly different networks.
  #
  # Route definitions live here; trips are read from flight_timetable_2026_12.csv
  # (the 2026/12/01–12/31 航班時刻表). Rows marked 僅飛 are special-date-only
  # flights and are left out of the regular trip plan.
  module FlightScheduleCatalog
    NOTE = "班次取自 2026 年 12 月航班時刻表（12/01–12/31），實際以航空公司公告為準。"
    COLOR = "#7c3aed"
    TIMETABLE_PATH = File.expand_path("flight_timetable_2026_12.csv", __dir__)
    DAY_CHARS = "一二三四五六日".chars.freeze
    OFF_DAY = "‥"
    SPECIAL_DATE_MARK = "僅"

    AIRLINES = {
      "mandarin" => { name: "華信航空", name_en: "Mandarin Airlines", code: "AE", color: "#7c3aed" },
      "uni" => { name: "立榮航空", name_en: "UNI Air", code: "B7", color: "#e11d48" },
      "daan" => { name: "德安航空", name_en: "Daan Airlines", code: "DA", color: "#0d9488" }
    }.freeze

    # `lat`/`lon` is the aerodrome reference point (flight tracks, live
    # positions). That point is often inside the fenced airfield, kilometres
    # from where a passenger actually arrives, so anything on foot uses
    # `terminal` (the passenger terminal) when present — see .terminal.
    AIRPORTS = {
      "tsa" => { name: "台北松山機場", name_en: "Taipei Songshan Airport", lat: 25.0697, lon: 121.5525, terminal: { lat: 25.0655, lon: 121.5520 } },
      "khh" => { name: "高雄小港機場", name_en: "Kaohsiung International Airport", lat: 22.5771, lon: 120.3500, terminal: { lat: 22.571, lon: 120.3447 } },
      "rmq" => { name: "台中清泉崗機場", name_en: "Taichung Airport", lat: 24.2647, lon: 120.6206, terminal: { lat: 24.253, lon: 120.5991 } },
      "cyi" => { name: "嘉義機場", name_en: "Chiayi Airport", lat: 23.4617, lon: 120.3925, terminal: { lat: 23.4546, lon: 120.4038 } },
      "tnn" => { name: "台南機場", name_en: "Tainan Airport", lat: 22.9504, lon: 120.2063, terminal: { lat: 22.9479, lon: 120.2157 } },
      "ttt" => { name: "台東豐年機場", name_en: "Taitung Airport", lat: 22.7547, lon: 121.1017, terminal: { lat: 22.7563, lon: 121.1069 } },
      "hun" => { name: "花蓮機場", name_en: "Hualien Airport", lat: 23.9769, lon: 121.6169, terminal: { lat: 24.0257, lon: 121.6138 } },
      "mzg" => { name: "澎湖馬公機場", name_en: "Penghu Magong Airport", lat: 23.5687, lon: 119.6283, terminal: { lat: 23.5604, lon: 119.6294 } },
      "cmj" => { name: "七美機場", name_en: "Qimei Airport", lat: 23.2083, lon: 119.4268, terminal: { lat: 23.2117, lon: 119.4179 } },
      "wot" => { name: "望安機場", name_en: "Wangan Airport", lat: 23.3324, lon: 119.5157, terminal: { lat: 23.3673, lon: 119.5019 } },
      "knh" => { name: "金門尚義機場", name_en: "Kinmen Airport", lat: 24.4279, lon: 118.3593 },
      "mfk" => { name: "馬祖南竿機場", name_en: "Matsu Nangan Airport", lat: 26.1598, lon: 119.9583 },
      "lzn" => { name: "馬祖北竿機場", name_en: "Matsu Beigan Airport", lat: 26.2242, lon: 119.9981, terminal: { lat: 26.2237, lon: 119.9994 } },
      "gni" => { name: "綠島機場", name_en: "Green Island Airport", lat: 22.6739, lon: 121.4664, terminal: { lat: 22.6725, lon: 121.4673 } },
      "kyd" => { name: "蘭嶼機場", name_en: "Orchid Island Airport", lat: 22.0270, lon: 121.5350, terminal: { lat: 22.0278, lon: 121.5359 } }
    }.freeze

    # Each route: one operator, one city pair. Trips come from the timetable CSV.
    ROUTE_DEFS = {
      # ── 華信航空 (AE) ──
      "mandarin_tsa_ttt" => { name: "華信 松山－台東", name_en: "Mandarin Songshan–Taitung", airline: "mandarin", from: "tsa", to: "ttt" },
      "mandarin_tsa_mzg" => { name: "華信 松山－馬公", name_en: "Mandarin Songshan–Magong", airline: "mandarin", from: "tsa", to: "mzg" },
      "mandarin_tsa_knh" => { name: "華信 松山－金門", name_en: "Mandarin Songshan–Kinmen", airline: "mandarin", from: "tsa", to: "knh" },
      "mandarin_tsa_mfk" => { name: "華信 松山－南竿", name_en: "Mandarin Songshan–Nangan", airline: "mandarin", from: "tsa", to: "mfk" },
      "mandarin_khh_mzg" => { name: "華信 高雄－馬公", name_en: "Mandarin Kaohsiung–Magong", airline: "mandarin", from: "khh", to: "mzg" },
      "mandarin_khh_knh" => { name: "華信 高雄－金門", name_en: "Mandarin Kaohsiung–Kinmen", airline: "mandarin", from: "khh", to: "knh" },
      "mandarin_khh_mfk" => { name: "華信 高雄－南竿", name_en: "Mandarin Kaohsiung–Nangan", airline: "mandarin", from: "khh", to: "mfk" },
      "mandarin_khh_hun" => { name: "華信 高雄－花蓮", name_en: "Mandarin Kaohsiung–Hualien", airline: "mandarin", from: "khh", to: "hun" },
      "mandarin_rmq_mzg" => { name: "華信 台中－馬公", name_en: "Mandarin Taichung–Magong", airline: "mandarin", from: "rmq", to: "mzg" },
      "mandarin_rmq_knh" => { name: "華信 台中－金門", name_en: "Mandarin Taichung–Kinmen", airline: "mandarin", from: "rmq", to: "knh" },
      "mandarin_rmq_hun" => { name: "華信 台中－花蓮", name_en: "Mandarin Taichung–Hualien", airline: "mandarin", from: "rmq", to: "hun" },

      # ── 立榮航空 (B7) ──
      "uni_tsa_ttt" => { name: "立榮 松山－台東", name_en: "UNI Songshan–Taitung", airline: "uni", from: "tsa", to: "ttt" },
      "uni_tsa_hun" => { name: "立榮 松山－花蓮", name_en: "UNI Songshan–Hualien", airline: "uni", from: "tsa", to: "hun" },
      "uni_tsa_mzg" => { name: "立榮 松山－馬公", name_en: "UNI Songshan–Magong", airline: "uni", from: "tsa", to: "mzg" },
      "uni_tsa_knh" => { name: "立榮 松山－金門", name_en: "UNI Songshan–Kinmen", airline: "uni", from: "tsa", to: "knh" },
      "uni_tsa_lzn" => { name: "立榮 松山－北竿", name_en: "UNI Songshan–Beigan", airline: "uni", from: "tsa", to: "lzn" },
      "uni_tsa_mfk" => { name: "立榮 松山－南竿", name_en: "UNI Songshan–Nangan", airline: "uni", from: "tsa", to: "mfk" },
      "uni_rmq_mfk" => { name: "立榮 台中－南竿", name_en: "UNI Taichung–Nangan", airline: "uni", from: "rmq", to: "mfk" },
      "uni_rmq_mzg" => { name: "立榮 台中－馬公", name_en: "UNI Taichung–Magong", airline: "uni", from: "rmq", to: "mzg" },
      "uni_rmq_knh" => { name: "立榮 台中－金門", name_en: "UNI Taichung–Kinmen", airline: "uni", from: "rmq", to: "knh" },
      "uni_khh_mzg" => { name: "立榮 高雄－馬公", name_en: "UNI Kaohsiung–Magong", airline: "uni", from: "khh", to: "mzg" },
      "uni_khh_knh" => { name: "立榮 高雄－金門", name_en: "UNI Kaohsiung–Kinmen", airline: "uni", from: "khh", to: "knh" },
      "uni_tnn_mzg" => { name: "立榮 台南－馬公", name_en: "UNI Tainan–Magong", airline: "uni", from: "tnn", to: "mzg" },
      "uni_tnn_knh" => { name: "立榮 台南－金門", name_en: "UNI Tainan–Kinmen", airline: "uni", from: "tnn", to: "knh" },
      "uni_cyi_mzg" => { name: "立榮 嘉義－馬公", name_en: "UNI Chiayi–Magong", airline: "uni", from: "cyi", to: "mzg" },
      "uni_cyi_knh" => { name: "立榮 嘉義－金門", name_en: "UNI Chiayi–Kinmen", airline: "uni", from: "cyi", to: "knh" },
      "uni_knh_mzg" => { name: "立榮 金門－馬公", name_en: "UNI Kinmen–Magong", airline: "uni", from: "knh", to: "mzg" },

      # ── 德安航空 (DA) ──
      "daan_ttt_kyd" => { name: "德安 台東－蘭嶼", name_en: "Daan Taitung–Orchid Island", airline: "daan", from: "ttt", to: "kyd" },
      "daan_ttt_gni" => { name: "德安 台東－綠島", name_en: "Daan Taitung–Green Island", airline: "daan", from: "ttt", to: "gni" },
      "daan_khh_wot" => { name: "德安 高雄－望安", name_en: "Daan Kaohsiung–Wangan", airline: "daan", from: "khh", to: "wot" },
      "daan_khh_cmj" => { name: "德安 高雄－七美", name_en: "Daan Kaohsiung–Qimei", airline: "daan", from: "khh", to: "cmj" },
      "daan_mzg_cmj" => { name: "德安 澎湖－七美", name_en: "Daan Magong–Qimei", airline: "daan", from: "mzg", to: "cmj" }
    }.freeze

    # Maps "airline from to" lookups to [route slug, direction] for CSV rows.
    # forward = route from → to, reverse = route to → from.
    def self.route_lookup
      ROUTE_DEFS.each_with_object({}) do |(slug, route), out|
        out[[ route[:airline], route[:from], route[:to] ]] = [ slug, "forward" ]
        out[[ route[:airline], route[:to], route[:from] ]] = [ slug, "reverse" ]
      end
    end

    # "一‥三‥五六日" → "dow_13567"; all seven days → "daily".
    def self.calendar_for(mask)
      raise ArgumentError, "day mask must have 7 positions: #{mask.inspect}" unless mask.length == DAY_CHARS.length

      days = mask.chars.each_with_index.filter_map do |char, index|
        next if char == OFF_DAY
        raise ArgumentError, "unexpected day mark #{char.inspect} in #{mask.inspect}" unless char == DAY_CHARS[index]

        index + 1
      end
      raise ArgumentError, "no operating day in #{mask.inspect}" if days.empty?
      return "daily" if days.length == DAY_CHARS.length

      "dow_#{days.join}"
    end

    def self.load_trips
      lookup = route_lookup
      airline_by_code = AIRLINES.each_with_object({}) { |(key, airline), out| out[airline[:code]] = key }

      CSV.read(TIMETABLE_PATH, headers: true).each_with_object(Hash.new { |h, k| h[k] = [] }) do |row, trips|
        # 僅飛 = operates only on listed special dates; not part of the regular plan.
        next if row["note"].to_s.include?(SPECIAL_DATE_MARK)

        airline = airline_by_code.fetch(row["airline"]) { raise KeyError, "unknown airline #{row['airline']}" }
        slug, direction = lookup.fetch([ airline, row["from"], row["to"] ]) do
          raise KeyError, "no route for #{row.to_h.inspect}"
        end

        trips[slug] << {
          calendar: calendar_for(row["days"]),
          direction: direction,
          times: [ row["dep"], row["arr"] ],
          flight: row["flight"].to_s.presence
        }.compact
      end
    end

    def self.build_routes
      trips = load_trips
      ROUTE_DEFS.to_h do |slug, route|
        [ slug, route.merge(source: "#{route[:name]} 國內線。#{NOTE}", trips: trips.fetch(slug, []).freeze) ]
      end.freeze
    end

    ROUTES = build_routes

    module_function

    def routes
      ROUTES
    end

    def airport(code)
      AIRPORTS[code.to_s]
    end

    # Passenger terminal position ({ lat:, lon: }) for walking / transfers.
    def terminal(airport)
      airport = AIRPORTS[airport.to_s] unless airport.is_a?(Hash)
      return nil unless airport

      airport[:terminal] || airport.slice(:lat, :lon)
    end

    def airline(code)
      AIRLINES[code.to_s]
    end

    def fetch(slug)
      ROUTES[slug.to_s]
    end
  end
end
