# frozen_string_literal: true

module Transit
  module FareLookup
    module Providers
      # 飛機: origin → destination airport; one block per airline that flies
      # the pair. Airline fares float with date and cabin and there is no open
      # data, so they come from lib/transit/fare_data/flight.csv; an airline
      # without a row is listed with a link to its own booking site.
      class Flight < Base
        AIRLINE_SITES = {
          "AE" => "https://www.mandarin-airlines.com/",
          "B7" => "https://www.uniair.com.tw/",
          "DA" => "https://www.dailyair.com/"
        }.freeze

        def initialize(manual: ManualFares.new(Importer::DATA_DIR.join("flight.csv")))
          @manual = manual
        end

        def steps
          %w[origin destination]
        end

        def choices(step, params)
          codes =
            if step == "destination"
              connected(params["origin"])
            else
              airports.keys
            end
          codes.map { |code| choice(code, airport_label(code), search: [ airports[code]["name"], airports[code]["name_en"], code ].join(" ")) }
        end

        def quote(params)
          origin = params["origin"].to_s
          destination = params["destination"].to_s
          return nil unless airports.key?(origin) && airports.key?(destination)

          names = [ airport_label(origin), airport_label(destination) ]
          operating = routes_between(origin, destination)
          return nil if operating.empty?

          groups = operating.map { |route| airline_group(route, origin, destination) }
          result(origin: names[0], destination: names[1], groups:, notes: [ t("notes.flight_floating") ])
        end

        private

        def airline_group(route, origin, destination)
          airline = localized(route["airline"], route["airline_en"])
          code = route["airline_code"].to_s
          found = @manual.find(airline_code: code, from: origin, to: destination)
          if found.empty?
            { "title" => "#{airline} #{code}", "unavailable" => "no_data", "url" => AIRLINE_SITES[code], "rows" => [] }.compact
          else
            rows = found.flat_map { |entry| entry["prices"].map { |passenger, price| row(passenger, price) } }
            group(rows, title: "#{airline} #{code}", note: found.filter_map { |entry| entry["note"] }.first)
          end
        end

        def routes
          Array(RouteCatalog.manifest["flight"])
        end

        # { "TSA" => { "name", "name_en" } }
        def airports
          @airports ||= routes.flat_map { |route| manifest_stations(route) }.each_with_object({}) do |station, found|
            found[station["ref"]] ||= station
          end
        end

        def airport_label(code)
          airport = airports[code]
          return code unless airport

          "#{localized(airport["name"], airport["name_en"])}（#{code}）"
        end

        def connected(origin)
          routes.filter_map do |route|
            codes = manifest_stations(route).map { |station| station["ref"] }
            (codes - [ origin.to_s ]) if codes.include?(origin.to_s)
          end.flatten.uniq
        end

        def routes_between(origin, destination)
          routes.select do |route|
            codes = manifest_stations(route).map { |station| station["ref"] }
            codes.include?(origin) && codes.include?(destination)
          end
        end
      end
    end
  end
end
