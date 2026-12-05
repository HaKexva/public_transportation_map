# frozen_string_literal: true

require "json"
require "fileutils"

module Transit
  module FareLookup
    # Pulls the origin–destination fare tables that exist as open data (metro
    # operators and HSR) from TDX and stores them as compact JSON under
    # lib/transit/fare_data. One-off / occasional (`rails fares:import`);
    # the pages read the files and make no TDX request.
    class Importer
      DATA_DIR = Rails.root.join("lib/transit/fare_data")

      # TDX FareClass → class kept per metro fare row, in file order.
      METRO_CLASSES = [ 1, 3, 4, 5, 7 ].freeze
      # TicketType 1 = 單程票; other ticket types are not labelled reliably, so skipped.
      SINGLE_TICKET = 1

      def initialize(client: nil, data_dir: DATA_DIR, pause: 0.3, logger: nil)
        @client = client || Transit::TdxClient.new
        @data_dir = Pathname(data_dir)
        @pause = pause
        @logger = logger || ->(message) { Rails.logger.info("[FareImport] #{message}") }
      end

      def call(operators: MetroFares::OPERATORS.keys, hsr: true)
        FileUtils.mkdir_p(@data_dir)
        done = {}
        Array(operators).each do |operator|
          done["metro:#{operator}"] = attempt("metro:#{operator}") { import_metro(operator) }
          sleep(@pause) if @pause.positive?
        end
        done["hsr"] = attempt("hsr") { import_hsr } if hsr
        done
      end

      def import_metro(operator)
        rows = @client.fetch_all("v2/Rail/Metro/ODFare/#{operator}")
        return log_empty("metro:#{operator}") if rows.empty?

        payload = build_metro(operator, rows)
        write("metro_#{operator.downcase}.json", payload)
        payload["stations"].size
      end

      def import_hsr
        rows = @client.fetch_all("v2/Rail/THSR/ODFare")
        return log_empty("hsr") if rows.empty?

        payload = build_hsr(rows)
        write("hsr.json", payload)
        payload["stations"].size
      end

      def build_metro(operator, rows)
        stations = {}
        fares = Hash.new { |hash, key| hash[key] = {} }
        rows.each do |row|
          from = name(row["OriginStationName"])
          to = name(row["DestinationStationName"])
          next if from.blank? || to.blank? || from == to

          remember_station(stations, row["OriginStationID"], row["OriginStationName"])
          remember_station(stations, row["DestinationStationID"], row["DestinationStationName"])
          fares[from][to] = metro_row(row)
        end
        {
          "operator" => operator,
          "fetched_at" => Time.current.iso8601,
          "classes" => METRO_CLASSES,
          "stations" => stations.values.sort_by { |station| station["ids"].first.to_s.then { |id| [ id[/\A\D+/].to_s, id[/\d+/].to_i, id ] } },
          "fares" => fares
        }
      end

      def build_hsr(rows)
        stations = {}
        fares = Hash.new { |hash, key| hash[key] = {} }
        rows.each do |row|
          from = name(row["OriginStationName"])
          to = name(row["DestinationStationName"])
          next if from.blank? || to.blank? || from == to

          remember_station(stations, row["OriginStationID"], row["OriginStationName"])
          remember_station(stations, row["DestinationStationID"], row["DestinationStationName"])
          fares[from][to] = Array(row["Fares"])
            .select { |fare| fare["TicketType"].to_i == SINGLE_TICKET && fare["Price"].to_i.positive? }
            .map { |fare| [ fare["CabinClass"].to_i, fare["FareClass"].to_i, fare["Price"].to_i ] }
        end
        {
          "fetched_at" => Time.current.iso8601,
          "stations" => stations.values.sort_by { |station| station["ids"].first.to_s },
          "fares" => fares
        }
      end

      private

      # One operator failing (quota, no table) must not lose the others.
      def attempt(label)
        yield
      rescue Transit::TdxClient::Error => e
        @logger.call("#{label} failed: #{e.message.truncate(160)}")
        nil
      end

      # [distance_km, price per METRO_CLASSES (nil when the class has none)]
      def metro_row(row)
        prices = Array(row["Fares"]).select { |fare| fare["TicketType"].to_i == SINGLE_TICKET }
        [ row["TravelDistance"].to_f.round(2) ] + METRO_CLASSES.map do |klass|
          candidates = prices.select { |fare| fare["FareClass"].to_i == klass }
          (candidates.find { |fare| fare["CitizenCode"].blank? } || candidates.first)&.dig("Price")&.to_i
        end
      end

      def remember_station(stations, id, name_hash)
        zh = name(name_hash)
        entry = (stations[zh] ||= { "name" => zh, "name_en" => name_hash.is_a?(Hash) ? name_hash["En"].to_s : "", "ids" => [] })
        entry["ids"] << id.to_s unless entry["ids"].include?(id.to_s)
      end

      def name(value)
        value.is_a?(Hash) ? value["Zh_tw"].to_s : value.to_s
      end

      def write(file, payload)
        @data_dir.join(file).write(JSON.generate(payload))
        @logger.call("wrote #{file}")
      end

      def log_empty(label)
        @logger.call("#{label}: TDX returned no fares")
        0
      end
    end
  end
end
