# frozen_string_literal: true

module Transit
  module FareLookup
    module Providers
      class Tra < Base
        TRAIN_ORDER = [ 1, 2, 3, 11, 4, 5, 10, 6, 7 ].freeze

        def initialize(fares: TraFares.new)
          @fares = fares
        end

        # Train types offered in the picker (type 11's name is not certain,
        # so it only shows up under 全部車種).
        PICKABLE = [ 1, 2, 3, 4, 5, 10, 6, 7 ].freeze
        ALL = "all"

        def steps
          %w[origin destination train_type]
        end

        def choices(step, params)
          return train_type_choices if step == "train_type"

          list = stations
          list = list.reject { |station| station["ref"] == params["origin"] } if step == "destination"
          list.map do |station|
            choice(
              station["ref"], "#{localized(station["name"], station["name_en"])}（#{station["ref"]}）",
              search: [ station["name"], station["name_en"], station["ref"] ].join(" ")
            )
          end
        end

        def quote(params)
          origin = stations.find { |station| station["ref"] == params["origin"].to_s }
          destination = stations.find { |station| station["ref"] == params["destination"].to_s }
          return nil unless origin && destination

          names = [ localized(origin["name"], origin["name_en"]), localized(destination["name"], destination["name_en"]) ]
          trains = @fares.fetch(origin["ref"], destination["ref"])
          return unavailable(origin: names[0], destination: names[1], reason: "no_data") if trains.empty?

          wanted = params["train_type"].to_s
          unless wanted.blank? || wanted == ALL
            trains = trains.select { |train| train[:train_type].to_s == wanted }
            return unavailable(origin: names[0], destination: names[1], reason: "no_data") if trains.empty?
          end

          groups = trains.sort_by { |train| TRAIN_ORDER.index(train[:train_type]) || 99 }.filter_map do |train|
            key = TraFares::TRAIN_TYPES[train[:train_type]]
            next unless key

            rows = train[:prices].filter_map { |klass, price| (passenger = CLASS_KEYS[klass]) && row(passenger, price) }
            { "title" => t("tra_trains.#{key}"), "rows" => rows }
          end
          # Train types priced the same share one block.
          groups = groups.group_by { |entry| entry["rows"] }.map do |rows, same|
            group(rows, title: same.map { |entry| entry["title"] }.join("／"))
          end
          result(origin: names[0], destination: names[1], groups:, notes: [ t("notes.tra_single_ticket") ])
        rescue TraFares::Unavailable
          unavailable(origin: names[0], destination: names[1], reason: "source_unavailable")
        end

        private

        def train_type_choices
          [ choice(ALL, t("tra_all"), default: true) ] +
            PICKABLE.map { |type| choice(type, t("tra_trains.#{TraFares::TRAIN_TYPES.fetch(type)}")) }
        end

        # Every station on every TRA line once, by TDX station id.
        def stations
          @stations ||= Array(RouteCatalog.manifest["tra"])
            .flat_map { |route| manifest_stations(route) }
            .select { |station| station["ref"].match?(/\A\d+\z/) }
            .uniq { |station| station["ref"] }
            .sort_by { |station| station["ref"].to_i }
        end
      end
    end
  end
end
