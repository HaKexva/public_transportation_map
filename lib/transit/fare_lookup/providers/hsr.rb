# frozen_string_literal: true

module Transit
  module FareLookup
    module Providers
      class Hsr < Base
        CABINS = { 1 => "standard", 2 => "business", 3 => "non_reserved" }.freeze

        def initialize(path: Importer::DATA_DIR.join("hsr.json"))
          @path = Pathname(path)
        end

        def steps
          %w[origin destination]
        end

        def choices(step, params)
          list = stations
          list = list.reject { |station| station["name"] == params["origin"] } if step == "destination"
          list.map { |station| choice(station["name"], localized(station["name"], station["name_en"]), search: [ station["name"], station["name_en"] ].join(" ")) }
        end

        def quote(params)
          origin = params["origin"].to_s
          destination = params["destination"].to_s
          names = [ label_for(origin), label_for(destination) ]
          entries = table&.dig("fares", origin, destination)
          return unavailable(origin: names[0], destination: names[1], reason: "no_data") if entries.blank?

          groups = entries.group_by(&:first).sort.filter_map do |cabin, rows|
            title = CABINS[cabin]
            next unless title

            group(
              rows.filter_map { |(_cabin, klass, price)| (key = CLASS_KEYS[klass]) && row(key, price) },
              title: t("hsr_cabins.#{title}")
            )
          end
          result(origin: names[0], destination: names[1], groups:, notes: [ t("notes.hsr_single_ticket") ])
        end

        private

        def stations
          table&.fetch("stations", []) || []
        end

        def label_for(name)
          station = stations.find { |entry| entry["name"] == name }
          station ? localized(station["name"], station["name_en"]) : name
        end

        def table
          return nil unless @path.exist?

          @table = nil if @table_mtime != @path.mtime.to_f
          @table_mtime = @path.mtime.to_f
          @table ||= JSON.parse(@path.read)
        end
      end
    end
  end
end
