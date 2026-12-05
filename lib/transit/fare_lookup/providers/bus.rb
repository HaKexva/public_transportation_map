# frozen_string_literal: true

module Transit
  module FareLookup
    module Providers
      # 公車: city → route → direction → board / alight stop. Fares come from
      # the TDX RouteFare snapshot. Section-priced routes are charged per
      # section crossed, so the price is a range when the stop pair could sit
      # on either side of a buffer zone; OD / stage priced routes only have an
      # adult range because the per-stop matrix is not kept.
      class Bus < Base
        CITY_ORDER = Geojson::BusCatalog::CITIES.map(&:id).freeze
        GREATER_TAIPEI = "GreaterTaipei"
        STOP_CACHE = {}
        STOP_CACHE_LIMIT = 40
        STOP_CACHE_LOCK = Mutex.new

        def initialize(details_query: nil)
          @details_query = details_query || ->(route_id) { Transit::BusRouteDetailsQuery.new(route_id:).call }
        end

        def steps
          %w[city route direction origin destination]
        end

        def choices(step, params)
          case step
          when "city" then cities
          when "route" then routes(params["city"])
          when "direction" then directions(params["route"]).map { |dir, stops| choice(dir, t("bus_direction", to: localized(stops.last["name"], stops.last["name_en"]))) }
          when "origin" then stop_choices(params["route"], params["direction"], 0...-1)
          when "destination" then stop_choices(params["route"], params["direction"], (params["origin"].to_i + 1)..)
          else []
          end
        end

        def quote(params)
          route = find_route(params["route"])
          stops = directions(params["route"])[params["direction"].to_s]
          return nil unless route && stops

          from = params["origin"].to_i
          to = params["destination"].to_i
          return nil unless stops[from] && stops[to] && to > from

          names = [ stop_label(stops[from]), stop_label(stops[to]) ]
          details = @details_query.call(route["id"])
          fare = details.is_a?(Hash) && !details[:error] ? details[:fare] : nil
          return unavailable(origin: names[0], destination: names[1], reason: "no_data") if fare.blank?

          build_quote(names, fare, details, stops.map { |stop| stop["name"] }, from, to, params["direction"].to_i)
        end

        private

        def build_quote(names, fare, details, stop_names, from, to, direction)
          notes = []
          groups =
            if fare[:free]
              notes << t("notes.bus_free")
              [ group([ row("adult", 0) ]) ]
            elsif fare[:pricing] == "section"
              low, high = section_range(fare[:buffer_zones], stop_names, from, to, direction)
              notes << (low == high ? t("notes.bus_section", sections: low) : t("notes.bus_section_range", low:, high:))
              notes << t("notes.bus_student_card") if student_card_cheaper?(fare[:prices])
              section_groups(fare[:prices], low, high)
            elsif fare[:adult_range]
              notes << t("notes.bus_od_range")
              [ group([ row("adult", *fare[:adult_range]) ]) ]
            else
              []
            end
          return unavailable(origin: names[0], destination: names[1], reason: "no_data") if groups.blank?

          notes << details[:ticket_description] if details[:ticket_description].present?
          result(origin: names[0], destination: names[1], groups:, notes:)
        end

        # Split 刷卡／投幣 when any class differs (大台北學生／軍警刷卡較便宜).
        def section_groups(prices, low, high)
          card = payment_rows(prices, "card", low, high)
          cash = payment_rows(prices, "cash", low, high)
          return [ group(cash.presence || card) ] if card.blank? || cash.blank? || card == cash

          [
            group(card, title: t("payment.card")),
            group(cash, title: t("payment.cash"))
          ]
        end

        def payment_rows(prices, payment, low, high)
          rows = Array(prices)
          tagged = rows.select { |price| price[:payment].to_s == payment }
          tagged = rows.select { |price| price[:payment].blank? } if tagged.empty?
          tagged.filter_map do |price|
            next if price[:fare_class].blank?

            row(price[:fare_class], price[:price] * low, price[:price] * high)
          end.uniq { |entry| entry["passenger"] }
        end

        def student_card_cheaper?(prices)
          card = Array(prices).find { |price| price[:fare_class] == "student" && price[:payment] == "card" }
          cash = Array(prices).find { |price| price[:fare_class] == "student" && price[:payment] == "cash" }
          card && cash && card[:price] < cash[:price]
        end

        # Sections the ride crosses: at least the zones it clearly passes,
        # at most every zone it touches (boarding / alighting inside one).
        def section_range(zones, names, from, to, direction)
          crossed_min = 0
          crossed_max = 0
          Array(zones).select { |zone| zone[:direction].to_i == direction }.each do |zone|
            first = names.index(zone[:from])
            last = first && names.each_index.find { |index| index >= first && names[index] == zone[:to] }
            if first.nil? || last.nil?
              crossed_max += 1
              next
            end
            crossed_min += 1 if from < first && to > last
            crossed_max += 1 if from <= last && to >= first
          end
          [ 1 + crossed_min, 1 + crossed_max ]
        end

        def cities
          present = bus_routes.map { |route| route["city_id"] }.uniq
          has_greater_taipei = present.any? { |id| Geojson::BusCatalog.greater_taipei_city?(id) }
          rows = []
          rows << choice(GREATER_TAIPEI, I18n.t("map.bus.regions.greater_taipei")) if has_greater_taipei
          CITY_ORDER.reject { |id| Geojson::BusCatalog.greater_taipei_city?(id) }
            .select { |id| present.include?(id) }
            .each { |id| rows << choice(id, I18n.t("map.bus.cities.#{id}", default: id)) }
          rows
        end

        def routes(city_id)
          routes_for_city(city_id)
            .sort_by { |route| natural_key(route["name"]) }
            .map do |route|
              ends = [ route["departure"], route["destination"] ].select(&:present?)
              ends = [ route["departure_en"], route["destination_en"] ].select(&:present?) if english? && route["departure_en"].present?
              label = localized(route["name"], route["name_en"])
              choice(
                route["id"], ends.size == 2 ? "#{label}（#{ends.join(" ⇄ ")}）" : label,
                search: [ route["name"], route["name_en"], route["ref"], route["departure"], route["destination"] ].join(" ")
              )
            end
        end

        def routes_for_city(city_id)
          city_id = city_id.to_s
          if city_id == GREATER_TAIPEI || Geojson::BusCatalog.greater_taipei_city?(city_id)
            return Geojson::BusCatalog.greater_taipei_routes(bus_routes)
          end

          bus_routes.select { |route| route["city_id"] == city_id }
        end

        def stop_choices(route_id, direction, range)
          stops = directions(route_id)[direction.to_s] || []
          picked = stops.each_with_index.to_a[range] || []
          picked.map { |stop, index| choice(index, "#{index + 1}. #{stop_label(stop)}", search: [ stop["name"], stop["name_en"] ].join(" ")) }
        end

        def stop_label(stop)
          localized(stop["name"], stop["name_en"])
        end

        def bus_routes
          Array(RouteCatalog.manifest["bus"])
        end

        def find_route(route_id)
          bus_routes.find { |route| route["id"] == route_id.to_s }
        end

        # { "0" => [{ "name", "name_en" }, ...], "1" => [...] } in travel order.
        def directions(route_id)
          route = find_route(route_id)
          return {} unless route && route["file"].present?

          path = Rails.public_path.join(route["file"].delete_prefix("/"))
          return {} unless path.exist?

          cached_stops(path)
        end

        def cached_stops(path)
          key = [ path.to_s, path.mtime.to_f ]
          STOP_CACHE_LOCK.synchronize do
            return STOP_CACHE[key] if STOP_CACHE.key?(key)

            STOP_CACHE.shift while STOP_CACHE.size >= STOP_CACHE_LIMIT
            stops = JSON.parse(path.read).fetch("features", [])
              .select { |feature| feature.dig("properties", "feature_type") == "station" }
              .group_by { |feature| feature.dig("properties", "direction").to_i.to_s }
              .transform_values { |features| features.map { |feature| feature["properties"].slice("name", "name_en") } }
              .sort.to_h
            STOP_CACHE[key] = stops
          end
        end

        def natural_key(text)
          text.to_s.scan(/\d+|\D+/).map { |part| part.match?(/\A\d+\z/) ? [ 0, part.to_i, "" ] : [ 1, 0, part ] }
        end
      end
    end
  end
end
