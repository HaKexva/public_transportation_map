# frozen_string_literal: true

require "test_helper"
require "tmpdir"

class Transit::FareLookupTest < ActiveSupport::TestCase
  def station_name(zh, en = zh)
    { "Zh_tw" => zh, "En" => en }
  end

  def metro_rows
    fares = ->(adult, other) { [ { "TicketType" => 1, "FareClass" => 1, "Price" => adult }, { "TicketType" => 1, "FareClass" => 3, "CitizenCode" => "TPE", "Price" => other }, { "TicketType" => 1, "FareClass" => 4, "Price" => other } ] }
    [
      { "OriginStationID" => "BL01", "OriginStationName" => station_name("頂埔", "Dingpu"), "DestinationStationID" => "BL02", "DestinationStationName" => station_name("永寧", "Yongning"), "Fares" => fares.call(20, 8), "TravelDistance" => 1.95 },
      { "OriginStationID" => "BL02", "OriginStationName" => station_name("永寧", "Yongning"), "DestinationStationID" => "BL01", "DestinationStationName" => station_name("頂埔", "Dingpu"), "Fares" => fares.call(20, 8), "TravelDistance" => 1.95 },
      { "OriginStationID" => "BL01", "OriginStationName" => station_name("頂埔"), "DestinationStationID" => "BL01", "DestinationStationName" => station_name("頂埔"), "Fares" => fares.call(20, 8), "TravelDistance" => 0 }
    ]
  end

  def with_data_dir
    Dir.mktmpdir { |dir| yield Pathname(dir) }
  end

  test "importer keeps single-ticket fares per class and skips same-station rows" do
    with_data_dir do |dir|
      payload = Transit::FareLookup::Importer.new(client: Object.new, data_dir: dir).build_metro("TRTC", metro_rows)

      assert_equal %w[頂埔 永寧], payload["stations"].map { |station| station["name"] }
      assert_equal [ 1.95, 20, 8, 8, nil, nil ], payload["fares"]["頂埔"]["永寧"]
      assert_nil payload["fares"]["頂埔"]["頂埔"]
    end
  end

  test "metro provider lists stations and quotes every class that has a price" do
    with_data_dir do |dir|
      Transit::FareLookup::Importer.new(client: Object.new, data_dir: dir).tap do |importer|
        dir.join("metro_trtc.json").write(JSON.generate(importer.build_metro("TRTC", metro_rows)))
      end
      provider = Transit::FareLookup::Providers::Metro.new(fares: Transit::FareLookup::MetroFares.new(data_dir: dir))

      assert_equal [ "TRTC" ], provider.choices("system", {}).map { |row| row["value"] }
      assert_equal [ "永寧" ], provider.choices("destination", { "system" => "TRTC", "origin" => "頂埔" }).map { |row| row["value"] }

      quote = provider.quote({ "system" => "TRTC", "origin" => "頂埔", "destination" => "永寧" })
      assert_equal [ [ "adult", 20 ], [ "child", 8 ], [ "senior", 8 ] ], quote["groups"].first["rows"].map { |row| [ row["passenger"], row["min"] ] }
      assert_equal 1.95, quote["distance_km"]
    end
  end

  test "metro quote without data says so" do
    with_data_dir do |dir|
      provider = Transit::FareLookup::Providers::Metro.new(fares: Transit::FareLookup::MetroFares.new(data_dir: dir))

      assert_equal "no_data", provider.quote({ "system" => "TRTC", "origin" => "甲", "destination" => "乙" })["unavailable"]
    end
  end

  test "hsr provider groups fares by cabin and skips other ticket types" do
    with_data_dir do |dir|
      rows = [ {
        "OriginStationID" => "0990", "OriginStationName" => station_name("南港"), "DestinationStationID" => "1000", "DestinationStationName" => station_name("台北"),
        "Fares" => [
          { "TicketType" => 1, "FareClass" => 1, "CabinClass" => 1, "Price" => 40 },
          { "TicketType" => 1, "FareClass" => 9, "CabinClass" => 1, "Price" => 20 },
          { "TicketType" => 1, "FareClass" => 1, "CabinClass" => 2, "Price" => 260 },
          { "TicketType" => 8, "FareClass" => 1, "CabinClass" => 1, "Price" => 35 }
        ]
      } ]
      path = dir.join("hsr.json")
      path.write(JSON.generate(Transit::FareLookup::Importer.new(client: Object.new, data_dir: dir).build_hsr(rows)))
      provider = Transit::FareLookup::Providers::Hsr.new(path:)

      quote = provider.quote({ "origin" => "南港", "destination" => "台北" })

      assert_equal [ "標準車廂", "商務車廂" ], quote["groups"].map { |group| group["title"] }
      assert_equal [ [ "adult", 40 ], [ "half", 20 ] ], quote["groups"].first["rows"].map { |row| [ row["passenger"], row["min"] ] }
    end
  end

  class FakeTdx
    attr_reader :calls

    def initialize(payload = nil, error: nil)
      @payload = payload
      @error = error
      @calls = 0
    end

    def get_json(_path, query: {})
      @calls += 1
      raise @error if @error

      @payload
    end
  end

  def tra_payload
    fares = ->(adult) { [ { "TicketType" => 1, "FareClass" => 1, "Price" => adult }, { "TicketType" => 1, "FareClass" => 3, "Price" => adult / 2 } ] }
    { "ODFares" => [
      { "TrainType" => 4, "Direction" => 0, "Fares" => fares.call(1345) },
      { "TrainType" => 4, "Direction" => 1, "Fares" => fares.call(386) },
      { "TrainType" => 7, "Direction" => 1, "Fares" => fares.call(174) }
    ] }
  end

  test "tra fares take the shorter way round the island and are cached on disk" do
    with_data_dir do |dir|
      tdx = FakeTdx.new(tra_payload)
      fares = Transit::FareLookup::TraFares.new(client: tdx, cache_dir: dir)

      first = fares.fetch("1000", "3300")
      second = fares.fetch("1000", "3300")

      assert_equal({ 1 => 386, 3 => 193 }, first.find { |train| train[:train_type] == 4 }[:prices])
      assert_equal first, second
      assert_equal 1, tdx.calls
    end
  end

  test "tra fares serve an expired copy when TDX cannot be reached, otherwise report unavailable" do
    with_data_dir do |dir|
      Transit::FareLookup::TraFares.new(client: FakeTdx.new(tra_payload), cache_dir: dir).fetch("1000", "3300")
      File.utime(10.days.ago.to_time, 10.days.ago.to_time, dir.join("1000-3300.json"))
      down = FakeTdx.new(error: Transit::TdxClient::RequestError.new("down"))

      assert Transit::FareLookup::TraFares.new(client: down, cache_dir: dir).fetch("1000", "3300").any?
      assert_raises(Transit::FareLookup::TraFares::Unavailable) do
        Transit::FareLookup::TraFares.new(client: down, cache_dir: dir).fetch("1000", "1100")
      end
    end
  end

  test "tra provider quotes per train type, fastest first" do
    with_data_dir do |dir|
      fares = Transit::FareLookup::TraFares.new(client: FakeTdx.new(tra_payload), cache_dir: dir)
      provider = Transit::FareLookup::Providers::Tra.new(fares:)

      quote = provider.quote({ "origin" => "1000", "destination" => "3300" })

      assert_equal [ "莒光", "普快車" ], quote["groups"].map { |group| group["title"] }
      assert_equal 386, quote["groups"].first["rows"].first["min"]
    end
  end

  test "tra provider puts train types with the same fare in one block" do
    with_data_dir do |dir|
      payload = { "ODFares" => [
        { "TrainType" => 1, "Direction" => 1, "Fares" => [ { "TicketType" => 1, "FareClass" => 1, "Price" => 500 } ] },
        { "TrainType" => 3, "Direction" => 1, "Fares" => [ { "TicketType" => 1, "FareClass" => 1, "Price" => 500 } ] },
        { "TrainType" => 6, "Direction" => 1, "Fares" => [ { "TicketType" => 1, "FareClass" => 1, "Price" => 322 } ] }
      ] }
      provider = Transit::FareLookup::Providers::Tra.new(fares: Transit::FareLookup::TraFares.new(client: FakeTdx.new(payload), cache_dir: dir))

      groups = provider.quote({ "origin" => "1000", "destination" => "3300" })["groups"]

      assert_equal [ "太魯閣／自強", "區間車" ], groups.map { |group| group["title"] }
    end
  end

  test "tra provider quotes only the chosen train type and defaults to all" do
    with_data_dir do |dir|
      provider = Transit::FareLookup::Providers::Tra.new(fares: Transit::FareLookup::TraFares.new(client: FakeTdx.new(tra_payload), cache_dir: dir))
      pair = { "origin" => "1000", "destination" => "3300" }

      only = provider.quote(pair.merge("train_type" => "7"))
      everything = provider.quote(pair.merge("train_type" => "all"))
      missing = provider.quote(pair.merge("train_type" => "1"))

      assert_equal [ "普快車" ], only["groups"].map { |group| group["title"] }
      assert_equal 2, everything["groups"].size
      assert_equal "no_data", missing["unavailable"]
    end
  end

  test "tra train type choices start with 全部車種 as the default" do
    choices = Transit::FareLookup::Providers::Tra.new.choices("train_type", {})

    assert_equal [ "all", true ], [ choices.first["value"], choices.first["default"] ]
    assert_equal "區間車", choices.find { |choice| choice["value"] == "6" }["label"]
    refute(choices.any? { |choice| choice["value"] == "11" })
  end

  test "tra provider reports an unreachable source instead of guessing" do
    with_data_dir do |dir|
      fares = Transit::FareLookup::TraFares.new(client: FakeTdx.new(error: Transit::TdxClient::RequestError.new("down")), cache_dir: dir)

      quote = Transit::FareLookup::Providers::Tra.new(fares:).quote({ "origin" => "1000", "destination" => "3300" })

      assert_equal "source_unavailable", quote["unavailable"]
    end
  end

  test "manual fares match a pair in either direction and ignore blank prices" do
    with_data_dir do |dir|
      csv = dir.join("flight.csv")
      csv.write("# comment\nairline_code,from,to,adult,student,child,senior,disabled,note\nAE,TSA,TTT,2000,,1000,,,淡季\n")
      manual = Transit::FareLookup::ManualFares.new(csv)

      forward = manual.find(airline_code: "AE", from: "TSA", to: "TTT")
      backward = manual.find(airline_code: "AE", from: "TTT", to: "TSA")

      assert_equal({ "adult" => 2000, "child" => 1000 }, forward.first["prices"])
      assert_equal forward, backward
      assert_empty manual.find(airline_code: "B7", from: "TSA", to: "TTT")
    end
  end

  test "flight provider lists priced airlines and links the rest to their sites" do
    with_data_dir do |dir|
      csv = dir.join("flight.csv")
      csv.write("airline_code,from,to,adult,student,child,senior,disabled,note\nAE,TSA,TTT,2000,,,,,\n")
      provider = Transit::FareLookup::Providers::Flight.new(manual: Transit::FareLookup::ManualFares.new(csv))

      groups = provider.quote({ "origin" => "TSA", "destination" => "TTT" })["groups"]

      priced = groups.find { |group| group["title"].include?("AE") }
      other = groups.find { |group| group["title"].include?("B7") }
      assert_equal [ [ "adult", 2000 ] ], priced["rows"].map { |row| [ row["passenger"], row["min"] ] }
      assert_equal "no_data", other["unavailable"]
      assert other["url"].start_with?("https://")
    end
  end

  test "ferry provider reads its CSV and otherwise reports no data" do
    with_data_dir do |dir|
      route = Array(RouteCatalog.manifest["ferry"]).first
      from, to = route["station_names"].each_slice(3).map(&:first).first(2)
      csv = dir.join("ferry.csv")
      csv.write("route_id,from,to,adult,student,child,senior,disabled,note\n#{route["id"]},#{from},#{to},30,,,,,\n")

      priced = Transit::FareLookup::Providers::Ferry.new(manual: Transit::FareLookup::ManualFares.new(csv))
        .quote({ "route" => route["id"], "origin" => from, "destination" => to })
      empty = Transit::FareLookup::Providers::Ferry.new(manual: Transit::FareLookup::ManualFares.new(dir.join("none.csv")))
        .quote({ "route" => route["id"], "origin" => from, "destination" => to })

      assert_equal 30, priced["groups"].first["rows"].first["min"]
      assert_equal "no_data", empty["unavailable"]
    end
  end

  test "bus fare cities merge Taipei and NewTaipei into Greater Taipei" do
    provider = Transit::FareLookup::Providers::Bus.new
    cities = provider.choices("city", {})

    assert_equal "GreaterTaipei", cities.first["value"]
    assert_equal "大台北", cities.first["label"]
    refute_includes cities.map { |row| row["value"] }, "Taipei"
    refute_includes cities.map { |row| row["value"] }, "NewTaipei"

    routes = provider.choices("route", { "city" => "GreaterTaipei" })
    city_ids = routes.map { |row| Array(RouteCatalog.manifest["bus"]).find { |entry| entry["id"] == row["value"] }&.dig("city_id") }.uniq
    assert_includes city_ids, "Taipei"
    assert_includes city_ids, "NewTaipei"
  end

  test "bus section fare multiplies by the sections crossed, as a range at buffer zones" do
    provider = Transit::FareLookup::Providers::Bus.new
    names = %w[A B C D E F G]
    zones = [ { direction: 0, from: "C", to: "D" } ]

    assert_equal [ 1, 1 ], provider.send(:section_range, zones, names, 0, 1, 0)
    assert_equal [ 2, 2 ], provider.send(:section_range, zones, names, 0, 5, 0)
    assert_equal [ 1, 2 ], provider.send(:section_range, zones, names, 0, 2, 0)
    assert_equal [ 1, 1 ], provider.send(:section_range, zones, names, 0, 5, 1)
  end

  test "bus provider quotes adult..military per class from the route's section fare" do
    route = Array(RouteCatalog.manifest["bus"]).find { |entry| entry["file"].present? }
    details = { fare: { pricing: "section", prices: [
      { fare_class: "adult", payment: "cash", price: 15 }, { fare_class: "child", payment: "cash", price: 8 },
      { fare_class: "adult", payment: "card", price: 15 }, { fare_class: "child", payment: "card", price: 8 }
    ], buffer_zones: [] } }
    provider = Transit::FareLookup::Providers::Bus.new(details_query: ->(_id) { details })
    direction = provider.send(:directions, route["id"]).keys.first

    quote = provider.quote({ "route" => route["id"], "direction" => direction, "origin" => "0", "destination" => "1" })

    assert_equal 1, quote["groups"].size
    assert_equal [ [ "adult", 15 ], [ "child", 8 ] ], quote["groups"].first["rows"].map { |row| [ row["passenger"], row["min"] ] }
  end

  test "bus provider splits card and cash when student tap fare is cheaper" do
    route = Array(RouteCatalog.manifest["bus"]).find { |entry| entry["file"].present? }
    details = { fare: { pricing: "section", prices: [
      { fare_class: "adult", payment: "cash", price: 15 },
      { fare_class: "student", payment: "cash", price: 15 },
      { fare_class: "adult", payment: "card", price: 15 },
      { fare_class: "student", payment: "card", price: 12 }
    ], buffer_zones: [] } }
    provider = Transit::FareLookup::Providers::Bus.new(details_query: ->(_id) { details })
    direction = provider.send(:directions, route["id"]).keys.first

    quote = provider.quote({ "route" => route["id"], "direction" => direction, "origin" => "0", "destination" => "1" })

    assert_equal [ "電子票證（刷卡）", "現金投幣" ], quote["groups"].map { |group| group["title"] }
    assert_equal 12, quote["groups"].first["rows"].find { |row| row["passenger"] == "student" }["min"]
    assert_equal 15, quote["groups"].last["rows"].find { |row| row["passenger"] == "student" }["min"]
    assert_match(/刷卡有折扣/, quote["notes"].join)
  end

  test "bus provider without fare data reports no data" do
    route = Array(RouteCatalog.manifest["bus"]).find { |entry| entry["file"].present? }
    provider = Transit::FareLookup::Providers::Bus.new(details_query: ->(_id) { { error: "not_found" } })
    direction = provider.send(:directions, route["id"]).keys.first

    quote = provider.quote({ "route" => route["id"], "direction" => direction, "origin" => "0", "destination" => "1" })

    assert_equal "no_data", quote["unavailable"]
  end
end
