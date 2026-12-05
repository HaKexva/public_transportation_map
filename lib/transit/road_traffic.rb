# frozen_string_literal: true

module Transit
  # Live congestion on every other road in Taiwan: 快速道路, 省道, 縣道 and
  # city streets, from TDX's Road/Traffic feeds (one feed for the 公路局 network
  # plus one per county / city). 國道 stays on FreewayTraffic, which needs no key.
  #
  # Two halves:
  #   * static — `import!` (rake traffic:import) turns every feed's section
  #     list + shapes into a grid of small tile files under storage/road_traffic.
  #     Run it once; again when roads change.
  #   * live — per feed, cached a few minutes, only for the feeds a request
  #     actually needs, so a busy map costs a handful of TDX calls.
  module RoadTraffic
    # The counties and cities TDX publishes Road/Traffic for; any other city
    # answers 400. 公路局 (Highway) covers the 省道 network of the whole island.
    CITIES = %w[
      Taipei Taoyuan Taichung Tainan Kaohsiung Keelung HsinchuCounty MiaoliCounty
      YunlinCounty PingtungCounty YilanCounty
    ].freeze
    HIGHWAY = "Highway"
    TILE_DEGREES = 0.25
    MIN_POINT_GAP_METERS = 12
    LIVE_TTL = 5.minutes
    LIVE_STALE = 3.hours
    # One request covers Highway (~6.5k) and every city feed (<2k). Paging at
    # 1000 burned the TDX quota into 429s so every live level came back blank.
    LIVE_PAGE_SIZE = 10_000
    MAX_TILES = 40
    MAX_SECTIONS = 6_000
    REQUEST_PAUSE = 1.2
    # TDX RoadClass: 1 國道, 2 快速道路, 3 省道, 4 縣道, 5+ 市區道路。
    # City streets (Taipei is mostly class 6) must appear once the map is in a
    # metro view; waiting until zoom 13 hid almost all urban congestion.
    ZOOM_CLASSES = { 0..8 => 2, 9..10 => 3, 11..99 => 99 }.freeze

    class << self
      # Tests inject ->(path) { json_hash_or_array }.
      attr_accessor :fetcher
      attr_writer :directory
    end

    module_function

    def directory
      @directory || Rails.root.join("storage/road_traffic")
    end

    def feeds
      [ HIGHWAY ] + CITIES
    end

    def feed_path(kind, feed)
      feed == HIGHWAY ? "v2/Road/Traffic/#{kind}/Highway" : "v2/Road/Traffic/#{kind}/City/#{feed}"
    end

    def available?
      Dir.glob(directory.join("tiles/*.json")).any?
    end

    # Whether live levels can be fetched at all (TDX switched on, key present).
    def live_available?
      return true if fetcher

      Transit::TdxClient.new.configured_for?(feed_path("Live", HIGHWAY))
    end

    # ---- static import ----------------------------------------------------

    # Writes the tile files. `only` limits the feeds; a feed TDX has no data
    # for is skipped with a log line instead of failing the whole import.
    def import!(only: nil, log: ->(_line) { })
      client = Transit::TdxClient.new(ignore_breaker: true)
      raise Transit::TdxClient::ConfigurationError, "TDX road traffic is not enabled (TDX_ENABLED=1 or TDX_TRAFFIC_ENABLED=1)" unless fetcher || client.configured_for?(feed_path("Section", HIGHWAY))

      tiles = Hash.new { |hash, key| hash[key] = [] }
      Array(only.presence || feeds).each do |feed|
        sections = build_feed(client, feed, log)
        log.call("#{feed}: #{sections.size} sections")
        sections.each { |section| tiles[tile_key(*section["coords"].first)] << section }
      end

      FileUtils.mkdir_p(directory.join("tiles"))
      # A partial import (only:) merges into the tiles of the other feeds.
      keep = only.present? ? existing_sections_excluding(Array(only)) : {}
      keep.each { |key, sections| tiles[key].concat(sections) }
      Dir.glob(directory.join("tiles/*.json")).each { |path| File.delete(path) }
      tiles.each { |key, sections| File.write(directory.join("tiles/#{key}.json"), JSON.generate(sections)) }
      File.write(directory.join("meta.json"), JSON.generate("imported_at" => Time.current.iso8601, "tiles" => tiles.size))
      tiles.values.sum(&:size)
    end

    def build_feed(client, feed, log)
      details = fetch_list(client, feed_path("Section", feed), log)
      names = {}
      details.each do |detail|
        entry = {
          "name" => detail["SectionName"].to_s,
          "road" => detail["RoadName"].to_s,
          "direction" => detail["RoadDirection"].to_s,
          "class" => detail["RoadClass"].to_i
        }
        names[detail["SectionID"].to_s] = entry
        Array(detail["LinkIDs"]).each { |link| names[link["LinkID"].to_s] ||= entry }
      end

      fetch_list(client, feed_path("SectionShape", feed), log).filter_map do |shape|
        coords = parse_linestring(shape["Geometry"])
        next if coords.length < 2

        id = shape["SectionID"].to_s
        info = names[id] || {}
        {
          "feed" => feed, "id" => id, "class" => info["class"] || 5,
          "name" => info["name"].presence || info["road"].to_s, "road" => info["road"].to_s,
          "direction" => info["direction"].to_s, "coords" => coords
        }
      end
    rescue Transit::TdxClient::Error => e
      log.call("#{feed}: skipped (#{e.message.to_s.truncate(100)})")
      []
    end

    def fetch_list(client, path, log)
      return Array(Transit::ResponseDecoder.list(fetcher.call(path))) if fetcher

      sleep(REQUEST_PAUSE)
      log.call("  GET #{path}")
      client.fetch_all(path)
    end

    def existing_sections_excluding(feeds)
      Dir.glob(directory.join("tiles/*.json")).to_h do |path|
        sections = JSON.parse(File.read(path)).reject { |section| feeds.include?(section["feed"]) }
        [ File.basename(path, ".json"), sections ]
      end
    end

    def parse_linestring(text)
      body = text.to_s[/\((.*)\)/m, 1].to_s
      points = body.split(",").filter_map do |pair|
        lon, lat = pair.strip.split(/\s+/).map { |value| Float(value, exception: false) }
        [ lat.round(5), lon.round(5) ] if lat && lon
      end
      FreewayTraffic.thin_by(points, MIN_POINT_GAP_METERS)
    end

    def tile_key(lat, lon)
      "#{(lat / TILE_DEGREES).floor}_#{(lon / TILE_DEGREES).floor}"
    end

    # ---- serving -----------------------------------------------------------

    # Roads in `bbox` ([south, west, north, east]) at `zoom`, with live levels
    # merged in: [{ "id", "name", "level", "speed", "coords" }].
    def snapshot(bbox, zoom)
      sections = sections_in(bbox, zoom)
      levels = live_levels(sections.map { |section| section["feed"] }.uniq)
      rows = sections.map do |section|
        live = levels[section["id"]]
        {
          "id" => "#{section['feed']}:#{section['id']}",
          "name" => section["name"], "road" => section["road"],
          "level" => live&.dig("level"), "speed" => live&.dig("speed"),
          "coords" => section["coords"]
        }
      end
      { "sections" => rows, "feeds" => sections.map { |section| section["feed"] }.uniq }
    end

    def max_class(zoom)
      ZOOM_CLASSES.find { |range, _| range.cover?(zoom.to_i) }&.last || 99
    end

    def sections_in(bbox, zoom)
      south, west, north, east = bbox
      limit = max_class(zoom)
      lat_range = (south / TILE_DEGREES).floor..(north / TILE_DEGREES).floor
      lon_range = (west / TILE_DEGREES).floor..(east / TILE_DEGREES).floor
      keys = lat_range.to_a.product(lon_range.to_a).first(MAX_TILES).map { |lat, lon| "#{lat}_#{lon}" }

      found = []
      keys.each do |key|
        load_tile(key).each do |section|
          next if section["class"] > limit || section["class"] <= 1 # 國道 has its own layer
          next unless intersects?(section, south, west, north, east)

          found << section
          return found if found.size >= MAX_SECTIONS
        end
      end
      found
    end

    def intersects?(section, south, west, north, east)
      section["coords"].any? { |lat, lon| lat.between?(south, north) && lon.between?(west, east) }
    end

    def load_tile(key)
      @tiles ||= {}
      path = directory.join("tiles/#{key}.json")
      mtime = File.mtime(path).to_i if File.exist?(path)
      cache_key = path.to_s
      cached = @tiles[cache_key]
      return cached[:sections] if cached && cached[:mtime] == mtime
      return [] unless mtime

      sections = JSON.parse(File.read(path))
      @tiles[cache_key] = { mtime:, sections: }
      @tiles.shift if @tiles.size > 80
      sections
    rescue JSON::ParserError
      []
    end

    # { section_id => { "level", "speed" } } across the feeds, each cached on its own.
    def live_levels(feeds)
      feeds.each_with_object({}) { |feed, memo| memo.merge!(feed_levels(feed)) }
    end

    def feed_levels(feed)
      result = StaleCache.fetch([ "road_traffic/live/v2", feed ], expires_in: LIVE_TTL, stale_for: LIVE_STALE) do
        parse_live(fetch_live(feed))
      end
      result.value || {}
    end

    def fetch_live(feed)
      path = feed_path("Live", feed)
      return fetcher.call(path) if fetcher

      client = Transit::TdxClient.new(max_wait: 12)
      raise Transit::TdxClient::ConfigurationError, "TDX road traffic is not enabled" unless client.configured_for?(path)

      client.get_json(path, query: { "$top" => LIVE_PAGE_SIZE, "$format" => "JSON" })
    end

    def parse_live(payload)
      Array(Transit::ResponseDecoder.list(payload)).each_with_object({}) do |row, memo|
        level = Integer(row["CongestionLevel"].to_s, exception: false)
        level = Integer(row["CongestionLevelID"].to_s, exception: false) if level.nil? || level.zero?
        next if level.nil? || level.zero? # 0 = no reading

        entry = { "level" => level, "speed" => row["TravelSpeed"].to_i }
        memo[row["SectionID"].to_s] = entry
        Array(row["LinkIDs"]).each { |link| memo[link["LinkID"].to_s] ||= entry }
      end
    end
  end
end
