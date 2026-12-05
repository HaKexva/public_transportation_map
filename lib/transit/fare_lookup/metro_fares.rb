# frozen_string_literal: true

module Transit
  module FareLookup
    # 捷運／輕軌: origin → destination single-ticket fares by passenger class,
    # read from the TDX ODFare tables imported by Importer.
    class MetroFares
      OPERATORS = {
        "TRTC" => "taipei_metro",
        "NTDLRT" => "danhai_lrt",
        "NTALRT" => "ankeng_lrt",
        "TYMC" => "taoyuan_metro",
        "TMRT" => "taichung_metro",
        "KRTC" => "kaohsiung_metro",
        "KLRT" => "kaohsiung_lrt"
      }.freeze

      # Parsed tables shared by every request: { path => [mtime, data] }.
      TABLES = {}
      TABLES_LOCK = Mutex.new

      def initialize(data_dir: Importer::DATA_DIR)
        @data_dir = Pathname(data_dir)
      end

      # Operators that have an imported table.
      def operators
        OPERATORS.keys.select { |operator| path(operator).exist? }
      end

      def stations(operator)
        table(operator)&.fetch("stations", []) || []
      end

      def quote(operator, origin, destination)
        data = table(operator)
        return nil unless data

        row = data.dig("fares", origin, destination)
        return nil unless row

        classes = data.fetch("classes")
        {
          distance_km: row.first,
          prices: classes.each_with_index.filter_map do |klass, index|
            price = row[index + 1]
            [ klass, price ] if price
          end.to_h
        }
      end

      private

      def path(operator)
        @data_dir.join("metro_#{operator.to_s.downcase}.json")
      end

      def table(operator)
        file = path(operator)
        return nil unless file.exist?

        TABLES_LOCK.synchronize do
          mtime, data = TABLES[file.to_s]
          return data if data && mtime == file.mtime.to_f

          data = JSON.parse(file.read)
          TABLES[file.to_s] = [ file.mtime.to_f, data ]
          data
        end
      end
    end
  end
end
