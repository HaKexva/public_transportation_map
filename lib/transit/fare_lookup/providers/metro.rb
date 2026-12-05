# frozen_string_literal: true

module Transit
  module FareLookup
    module Providers
      class Metro < Base
        def initialize(fares: MetroFares.new)
          @fares = fares
        end

        def steps
          %w[system origin destination]
        end

        def choices(step, params)
          case step
          when "system"
            @fares.operators.map { |operator| choice(operator, t("metro_systems.#{operator}")) }
          when "origin"
            stations(params["system"]).map { |station| station_choice(station) }
          when "destination"
            stations(params["system"]).reject { |station| station["name"] == params["origin"] }.map { |station| station_choice(station) }
          else
            []
          end
        end

        def quote(params)
          operator = params["system"].to_s
          origin = params["origin"].to_s
          destination = params["destination"].to_s
          found = @fares.quote(operator, origin, destination)
          names = [ label_for(operator, origin), label_for(operator, destination) ]
          return unavailable(origin: names[0], destination: names[1], reason: "no_data") unless found

          rows = found[:prices].map { |klass, price| row(CLASS_KEYS.fetch(klass), price) }
          result(
            origin: names[0], destination: names[1],
            groups: [ group(rows) ],
            distance_km: found[:distance_km].positive? ? found[:distance_km] : nil,
            notes: [ t("notes.metro_single_ticket") ]
          )
        end

        private

        def stations(operator)
          @fares.stations(operator.to_s)
        end

        def station_choice(station)
          ids = station["ids"].join("／")
          choice(
            station["name"], "#{localized(station["name"], station["name_en"])}（#{ids}）",
            search: [ station["name"], station["name_en"], *station["ids"] ].join(" ")
          )
        end

        def label_for(operator, name)
          station = stations(operator).find { |entry| entry["name"] == name }
          station ? localized(station["name"], station["name_en"]) : name
        end
      end
    end
  end
end
