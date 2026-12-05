# frozen_string_literal: true

require "digest"
require "json"
require "net/http"
require "zlib"

module Geojson
  # Manual via siblings when TDX publishes one shape but eBus lists timed
  # branches. Two modes:
  # - insert_stops: same geometry, add named poles (小10 經指南宮)
  # - blob_path: rebuild from 大臺北 GetBusShape / GetPathDetail (小11 經七張／救千宮)
  module BusViaSplits
    ENTRIES = {
      "taipei_s10" => {
        via: "經草湳大榕樹、貓纜指南宮站",
        via_en: "via Caonan Banyan Tree and Maokong Gondola Zhinan Temple Station",
        main_via: "本線",
        main_via_en: "main line",
        daily_trips: 3,
        insert_stops: [
          {
            direction: 1,
            after: "草湳",
            name: "草湳大榕樹",
            name_en: "Caonan Banyan Tree",
            ref: "TPE208663",
            station_id: "1165605289",
            coordinates: [ 121.60853783847634, 24.970109920680684 ]
          },
          {
            direction: 1,
            after: "岐山",
            name: "貓纜指南宮站",
            name_en: "Maokong Gondola Zhinan Temple Station",
            ref: "TPE208664",
            station_id: "1165606506",
            coordinates: [ 121.5899016, 24.9788899 ]
          }
        ]
      },
      # eBus 返程部分班次繞菁山路99巷：跳過菁山二／菁山一／菁山莊（平日 0640 0720 1140 1640 1730）.
      "taipei_s15sh" => {
        via: "繞駛菁山路99巷",
        via_en: "detour via Jingshan Rd. Lane 99",
        main_via: "不繞菁山路99巷",
        main_via_en: "skips Jingshan Rd. Lane 99",
        daily_trips: 5,
        off_days: %w[saturday sunday],
        drop_stops: [
          { direction: 1, names: %w[菁山二 菁山一 菁山莊] }
        ]
      },
      # eBus 平日 16:20 繞駛菁山遊憩區／菁山遊憩區一（假日停駛）.
      "taipei_s15" => {
        via: "繞駛菁山遊憩區",
        via_en: "detour via Jingshan Recreation Area",
        main_via: "本線",
        main_via_en: "main line",
        daily_trips: 1,
        off_days: %w[saturday sunday],
        insert_stops: [
          {
            direction: 0,
            after: "絹絲瀑布",
            name: "菁山遊憩區一",
            name_en: "Jingshan Township 1",
            ref: "TPE26423",
            station_id: "883",
            coordinates: [ 121.56106, 25.15165 ]
          },
          {
            direction: 0,
            after: "菁山遊憩區一",
            name: "菁山遊憩區",
            name_en: "Jingshan Recreation Area",
            ref: "TPE26424",
            station_id: "1165603337",
            coordinates: [ 121.558374, 25.151715 ]
          },
          {
            direction: 1,
            after: "松園",
            name: "菁山遊憩區",
            name_en: "Jingshan Recreation Area",
            ref: "TPE58992",
            station_id: "842",
            coordinates: [ 121.55865, 25.15167 ]
          },
          {
            direction: 1,
            after: "菁山遊憩區",
            name: "菁山遊憩區一",
            name_en: "Jingshan Township 1",
            ref: "TPE26425",
            station_id: "884",
            coordinates: [ 121.5613198, 25.1513866 ]
          }
        ]
      },
      # eBus ①不經救千宮及捷運七張站 ②經捷運七張站 ③經救千宮
      "taipei_s11" => {
        main_via: "不經救千宮及捷運七張站",
        main_via_en: "skips Jiouqian Temple and MRT Qizhang",
        blob_route_id: 11073,
        blob_feed: "blobbus",
        siblings: [
          {
            via: "經捷運七張站",
            via_en: "via MRT Qizhang Sta.",
            path_attribute_id: 157883,
            daily_trips: 2,
            off_days: %w[saturday sunday]
          },
          {
            via: "經救千宮",
            via_en: "via Jiouqian Temple",
            path_attribute_id: 157882,
            daily_trips: 4,
            holiday_trips: 3
          }
        ]
      },
      # eBus ①不經莊頂 ②經莊頂（加停指福宮／莊頂路）.
      "taipei_s17" => {
        main_via: "不經莊頂",
        main_via_en: "skips Zhuangding",
        blob_route_id: 11209,
        blob_feed: "blobbus",
        rebuild_main_path_attribute_id: 112090,
        main_daily_trips: 14,
        main_holiday_trips: 7,
        siblings: [
          {
            via: "繞駛莊頂路",
            via_en: "detour via Zhuangding Rd.",
            path_attribute_id: 112120,
            daily_trips: 7,
            holiday_trips: 5
          }
        ]
      },
      # eBus ①不經合誠宮 ②經合誠宮（返程繞駛平菁街106巷加停合誠宮）.
      "taipei_s19" => {
        main_via: "不經合誠宮",
        main_via_en: "skips Hecheng Temple",
        blob_route_id: 11213,
        blob_feed: "blobbus",
        rebuild_main_path_attribute_id: 112130,
        main_daily_trips: 9,
        main_holiday_trips: 15,
        siblings: [
          {
            via: "繞駛平菁街106巷",
            via_en: "detour via Pingjing St. Lane 106",
            path_attribute_id: 112150,
            daily_trips: 8,
            holiday_trips: 5
          }
        ]
      },
      # eBus 平常日 07:00 返程經立農國小一、不行經八仙里（假日無此班）.
      "taipei_s21" => {
        main_via: "本線",
        main_via_en: "main line",
        blob_route_id: 11136,
        blob_feed: "blobbus",
        rebuild_main_path_attribute_id: 111360,
        main_daily_trips: 7,
        main_holiday_trips: 6,
        siblings: [
          {
            via: "經立農國小一",
            via_en: "via Linong Elementary School 1",
            path_attribute_id: 161317,
            daily_trips: 1,
            off_days: %w[saturday sunday]
          }
        ]
      },
      # eBus 例假日加班車：關渡碼頭–捷運關渡站直達（1410–1810）.
      "taipei_s23" => {
        main_via: "本線",
        main_via_en: "main line",
        blob_route_id: 11122,
        blob_feed: "blobbus",
        rebuild_main_path_attribute_id: 111220,
        main_daily_trips: 22,
        main_holiday_trips: 14,
        siblings: [
          {
            via: "假日直達捷運關渡站",
            via_en: "holiday express to MRT Guandu",
            path_attribute_id: 162439,
            daily_trips: 0,
            holiday_trips: 5
          }
        ]
      },
      # eBus ①不經中山北路 ②經中山北路（返程經中山北路7段219巷；0740／1120／1700／1830）.
      "taipei_s36" => {
        main_via: "不經中山北路",
        main_via_en: "skips Zhongshan N. Rd.",
        blob_route_id: 11064,
        blob_feed: "blobbus",
        rebuild_main_path_attribute_id: 110640,
        main_daily_trips: 27,
        main_holiday_trips: 27,
        siblings: [
          {
            via: "經中山北路七段",
            via_en: "via Zhongshan N. Rd. Sec. 7",
            path_attribute_id: 111330,
            daily_trips: 4,
            holiday_trips: 4
          }
        ]
      },
      # eBus ①經245巷34弄 ②經296、350、500巷 ③經296、350巷 ④經陽明山國小 (+ combinations).
      "taipei_s16" => {
        main_via: "無繞駛",
        main_via_en: "no detour",
        blob_route_id: 11208,
        blob_feed: "blobbus",
        rebuild_main_path_attribute_id: 112080,
        main_daily_trips: 17,
        main_holiday_trips: 8,
        siblings: [
          {
            via: "繞駛永公路296、350、500巷",
            via_en: "via Yonggong Rd. Lanes 296, 350, and 500",
            path_attribute_id: 158476,
            daily_trips: 2,
            off_days: %w[saturday sunday]
          },
          {
            via: "繞駛陽明山國小",
            via_en: "via Yangmingshan Elementary School",
            path_attribute_id: 158478,
            daily_trips: 3,
            off_days: %w[saturday sunday]
          },
          {
            via: "繞駛永公路245巷34弄",
            via_en: "via Yonggong Rd. Lane 245 Alley 34",
            path_attribute_id: 158479,
            daily_trips: 3,
            holiday_trips: 1
          },
          {
            via: "繞駛永公路350巷",
            via_en: "via Yonggong Rd. Lane 350",
            path_attribute_id: 158794,
            daily_trips: 0,
            holiday_trips: 1
          },
          {
            via: "繞駛永公路245巷34弄、296、350巷",
            via_en: "via Yonggong Rd. Lane 245 Alley 34 and Lanes 296, 350",
            path_attribute_id: 160669,
            daily_trips: 0,
            holiday_trips: 1
          },
          {
            via: "繞駛永公路296、350巷",
            via_en: "via Yonggong Rd. Lanes 296 and 350",
            path_attribute_id: 162470,
            daily_trips: 1,
            holiday_trips: 1
          },
          {
            # eBus 假日 09:50 (user listed under 296/350/500; officially also via 245巷34弄).
            via: "繞駛永公路245巷34弄、296、350、500巷",
            via_en: "via Yonggong Rd. Lane 245 Alley 34 and Lanes 296, 350, 500",
            path_attribute_id: 160670,
            daily_trips: 0,
            holiday_trips: 1
          }
        ]
      }
    }.freeze
    SHAPE_SNAP_METERS = 120.0

    module_function

    def apply!(bus_root: Geojson::BusLayout.bus_root)
      ENTRIES.count do |route_id, entry|
        path = Geojson::BusLayout.find_geojson(route_id)
        next false unless path&.exist?

        split!(path, entry)
      end
    end

    def split!(path, entry)
      data = JSON.parse(File.read(path))
      if entry[:siblings]
        split_blob_siblings!(path, data, entry)
      else
        split_insert_stops!(path, data, entry)
      end
    end

    def split_insert_stops!(path, data, entry)
      properties = data["properties"] || {}
      return false if properties["via"].to_s == entry[:via]

      slug = "#{properties["id"]}_#{Digest::SHA1.hexdigest(entry[:via])[0, 10]}"
      out_path = File.join(File.dirname(path), "#{slug}.geojson")

      sibling = data.deep_dup
      changed = false
      changed = true if entry[:insert_stops] && insert_stops!(sibling, entry[:insert_stops])
      changed = true if entry[:drop_stops] && drop_stops!(sibling, entry[:drop_stops])
      return false unless changed

      write_labels!(sibling, slug:, entry:)
      if entry[:off_days]&.include?("saturday") && !entry.key?(:holiday_trips)
        sibling["properties"].delete("holiday_trips")
      end
      File.write(out_path, "#{JSON.pretty_generate(sibling)}\n")
      label_main!(path, data, entry) if entry[:main_via]
      true
    end

    def split_blob_siblings!(path, data, entry)
      properties = data["properties"] || {}
      base_id = properties["id"].to_s
      written = false

      if entry[:rebuild_main_path_attribute_id]
        main_entry = {
          via: entry[:main_via],
          via_en: entry[:main_via_en],
          path_attribute_id: entry[:rebuild_main_path_attribute_id],
          daily_trips: entry[:main_daily_trips],
          holiday_trips: entry[:main_holiday_trips]
        }.compact
        rebuilt = build_blob_collection(data, entry, main_entry, keep_id: true)
        if rebuilt && properties["via"].to_s != entry[:main_via].to_s
          File.write(path, "#{JSON.pretty_generate(rebuilt)}\n")
          data.replace(rebuilt)
          written = true
        end
      end

      Array(entry[:siblings]).each do |sibling_entry|
        next if sibling_file_current?(path, base_id, sibling_entry)

        sibling = build_blob_collection(data, entry, sibling_entry, keep_id: false)
        next unless sibling

        slug = sibling.dig("properties", "id")
        out_path = File.join(File.dirname(path), "#{slug}.geojson")
        File.write(out_path, "#{JSON.pretty_generate(sibling)}\n")
        written = true
      end
      label_main!(path, data, entry) if entry[:main_via] && (written || properties["via"].to_s != entry[:main_via])
      written || properties["via"].to_s != entry[:main_via].to_s
    end

    def sibling_file_current?(path, base_id, sibling_entry)
      slug = "#{base_id}_#{Digest::SHA1.hexdigest(sibling_entry[:via])[0, 10]}"
      out_path = File.join(File.dirname(path), "#{slug}.geojson")
      return false unless File.exist?(out_path)

      existing = JSON.parse(File.read(out_path))
      existing.dig("properties", "via").to_s == sibling_entry[:via].to_s &&
        Array(existing["features"]).count { |f| f.dig("geometry", "type") == "LineString" } == 2
    rescue JSON::ParserError
      false
    end

    def build_blob_collection(data, entry, sibling_entry, keep_id:)
      route_id = entry[:blob_route_id]
      path_id = sibling_entry[:path_attribute_id]
      feed = entry[:blob_feed] || "blobbus"
      stops = blob_path_stops(feed, route_id, path_id)
      return nil if stops.values.all?(&:blank?)

      shapes = blob_shapes(feed, route_id, path_id, stops: stops)
      shapes = blob_shapes(feed, route_id, -1, stops: stops) if shapes[0].blank? || shapes[1].blank?
      return nil if shapes[0].blank? || shapes[1].blank?

      sibling = data.deep_dup
      properties = sibling["properties"]
      base_id = properties["id"].to_s
      slug = keep_id ? base_id : "#{base_id}_#{Digest::SHA1.hexdigest(sibling_entry[:via])[0, 10]}"
      features = []
      [ 0, 1 ].each do |direction|
        line = clip_line_to_stops(shapes[direction], stops[direction])
        next if line.blank?

        features << {
          "type" => "Feature",
          "properties" => {
            "feature_type" => "route",
            "direction" => direction,
            "name" => properties["name"],
            "color" => properties["color"]
          },
          "geometry" => { "type" => "LineString", "coordinates" => line }
        }
        Array(stops[direction]).each do |stop|
          features << stop_feature(sibling, stop.merge(direction: direction), direction)
        end
      end
      return nil if features.none? { |f| f.dig("geometry", "type") == "LineString" }

      sibling["features"] = features
      write_labels!(sibling, slug:, entry: sibling_entry)
      if sibling_entry.key?(:holiday_trips)
        sibling["properties"]["holiday_trips"] = sibling_entry[:holiday_trips]
      elsif sibling_entry[:off_days]&.include?("saturday")
        sibling["properties"].delete("holiday_trips")
      end
      if (last = stops[0]&.last)
        sibling["properties"]["destination"] = last[:name]
        sibling["properties"]["destination_en"] = last[:name_en]
      end
      sibling
    end

    def blob_shapes(feed, route_id, sub_route_id, stops: nil)
      rows = JSON.parse(blob(feed, "GetBusShape.gz"))
        .select { |row| row["RouteID"].to_i == route_id.to_i && row["SubRouteID"].to_i == sub_route_id.to_i }
      lines = rows.map { |row| parse_wkt_line(row["wkt"]) }.reject(&:blank?)
      return {} if lines.size < 2

      if stops && stops[0].present? && stops[1].present?
        return assign_shapes_to_stops(lines, stops)
      end

      # Prefer the leg that starts farther north as outbound (劍潭／萬芳 side).
      ordered = lines.sort_by { |line| -line.first[1].to_f }
      { 0 => ordered[0], 1 => ordered[1] }
    end

    # Match each direction's first stop to the nearer shape tip, and orient the
    # line so it starts at that stop (needed for short shuttles like 小23).
    def assign_shapes_to_stops(lines, stops)
      remaining = lines.dup
      [ 0, 1 ].to_h do |direction|
        tip = stops[direction].first[:coordinates]
        best = remaining.min_by { |line| [ meters(line.first, tip), meters(line.last, tip) ].min }
        remaining.delete(best)
        oriented = meters(best.first, tip) <= meters(best.last, tip) ? best : best.reverse
        [ direction, oriented ]
      end
    end

    def clip_line_to_stops(line, stops)
      return line if line.blank? || stops.blank?

      first = stops.first[:coordinates]
      last = stops.last[:coordinates]
      i0 = nearest_index(line, first)
      i1 = nearest_index(line, last)
      return line if i0.nil? || i1.nil?
      return line if meters(line[i0], first) > SHAPE_SNAP_METERS || meters(line[i1], last) > SHAPE_SNAP_METERS

      if i0 <= i1
        line[i0..i1]
      else
        line[i1..i0].reverse
      end
    end

    def nearest_index(line, tip)
      line.each_index.min_by { |i| meters(line[i], tip) }
    end

    def meters(a, b)
      Math.hypot((a[0] - b[0]) * 101_000, (a[1] - b[1]) * 111_000)
    end

    def blob_path_stops(feed, route_id, path_attribute_id)
      stop_rows = Array(JSON.parse(blob(feed, "GetStop.gz"))["BusInfo"])
        .select { |row| row["routeId"].to_i == route_id.to_i }
      by_id = stop_rows.to_h { |row| [ row["Id"].to_i, row ] }
      path_rows = Array(JSON.parse(blob(feed, "GetPathDetail.gz"))["BusInfo"])
        .select { |row| row["pathAttributeId"].to_i == path_attribute_id.to_i }
        .sort_by { |row| row["sequenceNo"].to_i }

      grouped = { 0 => [], 1 => [] }
      path_rows.each do |row|
        stop = by_id[row["stopId"].to_i]
        next unless stop

        direction = stop["goBack"].to_i
        direction = 0 unless [ 0, 1 ].include?(direction)
        grouped[direction] << stop_hash(stop)
      end
      repair_shuttle_terminals!(grouped, stop_rows)
      grouped
    end

    # Short shuttles (小23 關渡碼頭–捷運關渡站) sometimes list only the
    # inbound terminus; prepend the outbound destination's inbound twin.
    def repair_shuttle_terminals!(grouped, stop_rows)
      outbound = grouped[0]
      inbound = grouped[1]
      return unless outbound.size >= 2 && inbound.size == 1
      return unless inbound.first[:name] == outbound.first[:name]

      dest_name = outbound.last[:name]
      return if inbound.any? { |stop| stop[:name] == dest_name }

      twin = stop_rows.find { |row|
        row["nameZh"].to_s == dest_name && row["goBack"].to_i == 1
      }
      inbound.unshift(stop_hash(twin)) if twin
    end

    def stop_hash(stop)
      {
        name: stop["nameZh"].to_s,
        name_en: stop["nameEn"].to_s.presence || stop["nameZh"].to_s,
        ref: "TPE#{stop["Id"]}",
        station_id: stop["stopLocationId"].to_s,
        coordinates: [ stop["longitude"].to_f, stop["latitude"].to_f ]
      }
    end

    def parse_wkt_line(wkt)
      wkt.to_s.scan(/([\d.]+)\s+([\d.]+)/).map { |lon, lat| [ lon.to_f, lat.to_f ] }
    end

    def blob(feed, file)
      response = Net::HTTP.get_response(URI("#{Transit::BusFleet::BLOB_BASE}/#{feed}/#{file}"))
      raise "#{feed}/#{file} HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      body = response.body
      body = Zlib.gunzip(body) if body.byteslice(0, 2)&.bytes == [ 0x1f, 0x8b ]
      body.force_encoding(Encoding::UTF_8).delete_prefix("\uFEFF")
    end

    def drop_stops!(data, specs)
      features = data["features"]
      changed = false
      Array(specs).each do |spec|
        direction = spec[:direction].to_i
        names = Array(spec[:names]).map(&:to_s).reject(&:blank?)
        next if names.empty?

        before = features.length
        features.reject! do |feature|
          feature.dig("geometry", "type") == "Point" &&
            feature.dig("properties", "direction").to_i == direction &&
            names.include?(feature.dig("properties", "name").to_s)
        end
        changed = true if features.length < before
      end
      data["features"] = features
      changed
    end

    def insert_stops!(data, specs)
      features = data["features"]
      changed = false
      Array(specs).each do |spec|
        direction = spec[:direction].to_i
        name = spec[:name].to_s
        next if name.blank?
        next if features.any? { |feature|
          feature.dig("geometry", "type") == "Point" &&
            feature.dig("properties", "direction").to_i == direction &&
            feature.dig("properties", "name").to_s == name
        }

        anchor = spec[:after].to_s.presence || spec[:before].to_s.presence
        index = features.index { |feature|
          feature.dig("geometry", "type") == "Point" &&
            feature.dig("properties", "direction").to_i == direction &&
            feature.dig("properties", "name").to_s == anchor
        }
        next unless index

        insert_at = spec[:before].present? ? index : index + 1
        features.insert(insert_at, stop_feature(data, spec, direction))
        changed = true
      end
      changed
    end

    def stop_feature(data, spec, direction)
      {
        "type" => "Feature",
        "properties" => {
          "feature_type" => "station",
          "ref" => spec[:ref].to_s,
          "name" => spec[:name].to_s,
          "name_en" => spec[:name_en].to_s.presence || spec[:name].to_s,
          "line" => data.dig("properties", "name"),
          "color" => data.dig("properties", "color"),
          "direction" => direction,
          "station_id" => spec[:station_id].to_s.presence
        }.compact,
        "geometry" => {
          "type" => "Point",
          "coordinates" => Array(spec[:coordinates]).map(&:to_f)
        }
      }
    end

    def write_labels!(data, slug:, entry:)
      properties = data["properties"]
      ref = properties["ref"]
      via = entry[:via]
      via_en = entry[:via_en]
      name = "#{ref}（#{via}）"
      name_en = "#{ref} (#{via_en})"
      data["id"] = slug if data.key?("id")
      data["name"] = name
      properties.merge!(
        "id" => slug,
        "name" => name,
        "name_en" => name_en,
        "via" => via,
        "via_en" => via_en
      )
      properties["daily_trips"] = entry[:daily_trips] if entry.key?(:daily_trips)
      properties["off_days"] = entry[:off_days] if entry[:off_days]
      data["features"].each do |feature|
        next unless feature["properties"]

        if feature.dig("geometry", "type") == "Point"
          feature["properties"]["line"] = name
        else
          feature["properties"]["name"] = name
          feature["properties"]["name_en"] = name_en
        end
      end
      data
    end

    def label_main!(path, data, entry)
      properties = data["properties"] || {}
      return if properties["via"].to_s == entry[:main_via]

      ref = properties["ref"]
      via = entry[:main_via]
      via_en = entry[:main_via_en]
      name = "#{ref}（#{via}）"
      name_en = "#{ref} (#{via_en})"
      data["name"] = name if data.key?("name")
      properties.merge!(
        "name" => name,
        "name_en" => name_en,
        "via" => via,
        "via_en" => via_en
      )
      data["features"].each do |feature|
        next unless feature["properties"]

        if feature.dig("geometry", "type") == "Point"
          feature["properties"]["line"] = name
        else
          feature["properties"]["name"] = name
          feature["properties"]["name_en"] = name_en
        end
      end
      File.write(path, "#{JSON.pretty_generate(data)}\n")
    end
  end
end
