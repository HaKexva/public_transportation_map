# frozen_string_literal: true

require "csv"

module Transit
  module FareLookup
    # Fares somebody typed in from the operator's own tariff (ferries and
    # airlines publish no open fare data). One row per route/pair, one column
    # per passenger type; a blank price means "not known". Lines starting
    # with # are comments.
    class ManualFares
      PASSENGERS = %w[adult student child senior disabled].freeze

      def initialize(path)
        @path = Pathname(path)
      end

      # Rows whose `keys` columns equal `values`, either direction of the
      # from/to pair. [{ "note" => , "prices" => { "adult" => 123 } }]
      def find(keys_and_values)
        rows.filter_map do |row|
          next unless keys_and_values.all? { |key, value| row[key.to_s].to_s == value.to_s } || reversed?(row, keys_and_values)

          prices = PASSENGERS.to_h { |passenger| [ passenger, Integer(row[passenger].to_s.strip, exception: false) ] }.compact
          { "note" => row["note"].presence, "prices" => prices } if prices.any?
        end
      end

      private

      def reversed?(row, keys_and_values)
        return false unless keys_and_values.key?(:from) && keys_and_values.key?(:to)

        swapped = keys_and_values.merge(from: keys_and_values[:to], to: keys_and_values[:from])
        swapped.all? { |key, value| row[key.to_s].to_s == value.to_s }
      end

      def rows
        return [] unless @path.exist?

        @rows = nil if @mtime != @path.mtime.to_f
        @mtime = @path.mtime.to_f
        @rows ||= CSV.parse(@path.read, headers: true, skip_lines: /\A\s*#/).map(&:to_h)
      end
    end
  end
end
