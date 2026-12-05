# frozen_string_literal: true

module Transit
  module FareLookup
    module Providers
      # 渡輪: route → terminals. There is no open fare data for ferries, so
      # fares come from lib/transit/fare_data/ferry.csv (typed in from the
      # operators' tariffs); a route without a row says so.
      class Ferry < Base
        def initialize(manual: ManualFares.new(Importer::DATA_DIR.join("ferry.csv")))
          @manual = manual
        end

        def steps
          %w[route origin destination]
        end

        def choices(step, params)
          case step
          when "route"
            routes.map { |route| choice(route["id"], localized(route["name"], route["name_en"]), search: [ route["name"], route["name_en"], route["operator"] ].join(" ")) }
          when "origin"
            terminals(params["route"]).map { |terminal| terminal_choice(terminal) }
          when "destination"
            terminals(params["route"]).reject { |terminal| terminal["name"] == params["origin"] }.map { |terminal| terminal_choice(terminal) }
          else []
          end
        end

        def quote(params)
          route = routes.find { |entry| entry["id"] == params["route"].to_s }
          return nil unless route

          from = terminals(route["id"]).find { |terminal| terminal["name"] == params["origin"] }
          to = terminals(route["id"]).find { |terminal| terminal["name"] == params["destination"] }
          return nil unless from && to

          names = [ localized(from["name"], from["name_en"]), localized(to["name"], to["name_en"]) ]
          operator = localized(route["operator"], route["operator_en"])
          rows = @manual.find(route_id: route["id"], from: from["name"], to: to["name"])
          if rows.empty?
            return unavailable(origin: names[0], destination: names[1], reason: "no_data", operator:)
          end

          groups = rows.map { |found| group(found["prices"].map { |passenger, price| row(passenger, price) }, note: found["note"]) }
          result(origin: names[0], destination: names[1], groups:, operator:, notes: [ t("notes.manual_source") ])
        end

        private

        def routes
          Array(RouteCatalog.manifest["ferry"])
        end

        def terminals(route_id)
          route = routes.find { |entry| entry["id"] == route_id.to_s }
          route ? manifest_stations(route) : []
        end

        def terminal_choice(terminal)
          choice(terminal["name"], localized(terminal["name"], terminal["name_en"]), search: [ terminal["name"], terminal["name_en"] ].join(" "))
        end
      end
    end
  end
end
