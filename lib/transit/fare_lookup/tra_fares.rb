# frozen_string_literal: true

require "fileutils"

module Transit
  module FareLookup
    # 臺鐵 origin → destination fares. TDX has no bulk table (one request per
    # station pair), so a pair is fetched when somebody asks for it and kept on
    # disk; an expired copy is still served if TDX cannot be reached.
    class TraFares
      class Unavailable < StandardError; end

      CACHE_DIR = Rails.root.join("tmp/cache/fares/tra")
      FRESH_FOR = 3.days

      # TDX v3 TrainType → locale key under fare_lookup.tra_trains.
      TRAIN_TYPES = {
        1 => "taroko", 2 => "puyuma", 3 => "tze_chiang", 4 => "chu_kuang", 5 => "fu_hsing",
        6 => "local", 7 => "ordinary", 10 => "fast_local", 11 => "tze_chiang_other"
      }.freeze

      def initialize(client: nil, cache_dir: CACHE_DIR)
        @client = client
        @cache_dir = Pathname(cache_dir)
      end

      # [{ train_type:, prices: { fare_class => price } }] — for a train type
      # that is priced both ways round the island (環島), the shorter way.
      def fetch(origin_id, destination_id)
        entries = cached(origin_id, destination_id)
        shortest_per_train_type(entries)
      end

      private

      def client
        @client ||= Transit::TdxClient.new
      end

      def cached(origin_id, destination_id)
        file = @cache_dir.join("#{origin_id}-#{destination_id}.json")
        stale = JSON.parse(file.read) if file.exist?
        return stale if stale && Time.current - file.mtime < FRESH_FOR

        fresh = download(origin_id, destination_id)
        FileUtils.mkdir_p(@cache_dir)
        file.write(JSON.generate(fresh))
        fresh
      rescue Transit::TdxClient::Error => e
        Rails.logger.warn("[TraFares] #{e.class}: #{e.message.truncate(160)}")
        return stale if stale

        raise Unavailable, e.message
      end

      def download(origin_id, destination_id)
        payload = client.get_json("v3/Rail/TRA/ODFare/#{origin_id}/to/#{destination_id}", query: { "$format" => "JSON" })
        Array(payload.is_a?(Hash) ? payload["ODFares"] : payload).map do |entry|
          {
            "train_type" => entry["TrainType"].to_i,
            "direction" => entry["Direction"].to_i,
            "prices" => Array(entry["Fares"])
              .select { |fare| fare["TicketType"].to_i == 1 && fare["Price"].to_i.positive? }
              .to_h { |fare| [ fare["FareClass"].to_s, fare["Price"].to_i ] }
          }
        end
      end

      def shortest_per_train_type(entries)
        entries.group_by { |entry| entry["train_type"] }.filter_map do |type, rows|
          priced = rows.select { |entry| entry["prices"]["1"] }
          best = priced.min_by { |entry| entry["prices"]["1"] }
          next unless best

          { train_type: type, prices: best["prices"].transform_keys(&:to_i) }
        end
      end
    end
  end
end
