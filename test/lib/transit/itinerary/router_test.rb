# frozen_string_literal: true

require "test_helper"

class Transit::ItineraryRouterTest < ActiveSupport::TestCase
  MONDAY = Time.zone.local(2026, 10, 26, 7, 40, 0)
  SUNDAY = Time.zone.local(2026, 10, 25, 8, 0, 0)

  test "rides a timetable after walking to the stop" do
    origin = { "name" => "出發", "lat" => 25.05 - (300.0 / 111_320), "lon" => 121.50 }
    graph = graph_with([
      route("local", "區間車", "rail", [
        stop("a", "甲站", 25.05, 121.50),
        stop("b", "乙站", 25.08, 121.50)
      ], "weekday" => { trips: [ [ 8 * 60, 8 * 60 + 20 ] ] })
    ])
    itinerary = search(graph, origin, point(25.08, 121.50, "乙站"), MONDAY).first

    assert_equal "earliest", itinerary["profile"]
    ride = itinerary["legs"].find { |leg| leg["kind"] == "ride" }
    assert_equal "台鐵", ride["name"]
    assert_equal "區間車", ride["line_name"]
    assert_equal (8 * 60 + 20) - (7 * 60 + 40), itinerary["duration_minutes"]
    assert itinerary["walk_minutes"].positive?
  end

  test "aligns a headway boarding to the next departure" do
    graph = graph_with([
      route("blue", "藍線", "metro", [
        stop("a", "甲", 25.0, 121.5),
        stop("b", "乙", 25.03, 121.5)
      ], "weekday" => { headways: [ { start: 6 * 60, end: 23 * 60, every: 6, ride: [ 4 ] } ] })
    ])
    depart = Time.zone.local(2026, 10, 26, 8, 2, 0)
    itinerary = search(graph, point(25.0, 121.5, "甲"), point(25.03, 121.5, "乙"), depart).first

    ride = itinerary["legs"].find { |leg| leg["kind"] == "ride" }
    assert_equal "08:06", Time.zone.parse(ride["board_at"]).strftime("%H:%M")
    assert_equal "08:10", Time.zone.parse(ride["alight_at"]).strftime("%H:%M")
    assert_equal 8, itinerary["duration_minutes"]
  end

  test "falls back to a taxi hop when nothing runs this week" do
    graph = graph_with([
      route("local", "區間車", "rail", [
        stop("a", "甲", 25.0, 121.5),
        stop("b", "乙", 25.05, 121.5)
      ], "date_2030-01-01" => { trips: [ [ 8 * 60, 8 * 60 + 20 ] ] })
    ])
    Transit::Itinerary::StreetPath.fetcher = lambda do |profile, *_coords|
      next nil unless profile == "car"

      { "geometry" => [ [ 25.0, 121.5 ], [ 25.02, 121.51 ], [ 25.05, 121.5 ] ], "meters" => 7_000.0, "seconds" => 600.0, "profile" => "car" }
    end
    results = search(graph, point(25.0, 121.5, "甲"), point(25.05, 121.5, "乙"), SUNDAY, allow_taxi: true)

    assert_equal [ "shuttle" ], results.map { |item| item["profile"] }
    # Routed over the road: geometry, distance and drive time come from the car path.
    taxi = results.first["legs"].first
    assert_equal 3, taxi["geometry"].length
    assert_equal 7_000.0, taxi["path_meters"]
    assert_equal "car", taxi["street_profile"]
    assert_equal 10 + Transit::Itinerary::Router::TAXI_WAIT_MINUTES, taxi["minutes"]
    assert_equal taxi["minutes"], results.first["duration_minutes"]
    leg = results.first["legs"].first
    assert leg["shuttle"]
    assert_equal I18n.t("map.itinerary.taxi"), leg["name"]
    assert_equal 0, results.first["walk_minutes"]
    assert results.first["duration_minutes"].positive?
  ensure
    Transit::Itinerary::StreetPath.fetcher = nil
  end

  test "does not offer a taxi hop unless the rider opts in" do
    graph = graph_with([
      route("local", "區間車", "rail", [
        stop("a", "甲", 25.0, 121.5),
        stop("b", "乙", 25.05, 121.5)
      ], "date_2030-01-01" => { trips: [ [ 8 * 60, 8 * 60 + 20 ] ] })
    ])
    results = search(graph, point(25.0, 121.5, "甲"), point(25.05, 121.5, "乙"), SUNDAY)

    assert(results.none? { |item| item["profile"] == "shuttle" })
    assert(results.none? { |item| Array(item["legs"]).any? { |leg| leg["shuttle"] } })
  end

  test "reaches a place far from any stop with a shuttle to the nearest line" do
    graph = graph_with([
      route("local", "區間車", "rail", [
        stop("a", "甲站", 25.0, 121.5),
        stop("b", "乙站", 25.2, 121.5)
      ], "weekday" => { trips: [ [ 8 * 60, 8 * 60 + 20 ] ] })
    ])
    # ~4.4 km from 甲站: no stop within walking range.
    origin = point(25.0 - 0.04, 121.5, "山裡")
    results = search(graph, origin, point(25.2, 121.5, "乙站"), MONDAY, allow_taxi: true)

    ride_itinerary = results.find { |item| item["legs"].any? { |leg| leg["kind"] == "ride" } }
    assert ride_itinerary, "expected a route that rides the line after a shuttle hop"
    assert ride_itinerary["legs"].first["shuttle"]
    assert_equal I18n.t("map.itinerary.relaxed_notice"), notice_for(graph, origin, point(25.2, 121.5, "乙站"), MONDAY, allow_taxi: true)
  end

  test "walks a few kilometres rather than returning nothing" do
    graph = graph_with([
      route("local", "區間車", "rail", [
        stop("a", "甲", 25.0, 121.5),
        stop("b", "乙", 25.3, 121.5)
      ], "weekday" => { trips: [ [ 8 * 60, 8 * 60 + 20 ] ] })
    ])
    results = search(graph, point(25.1, 121.5, "甲乙之間"), point(25.1 + 2000.0 / 111_320, 121.5, "不遠處"), MONDAY)

    assert_equal [ "walk" ], results.map { |item| item["profile"] }
  end

  test "offers an earlier transfer and a direct ride with fewer transfers" do
    graph = graph_with([
      route("direct", "直達公車", "bus", [
        stop("x", "起站", 25.0, 121.5),
        stop("z", "迄站", 25.02, 121.5)
      ], "weekday" => { trips: [ [ 8 * 60 + 10, 9 * 60 ] ] }),
      route("feeder", "接駁", "bus", [
        stop("x", "起站", 25.0, 121.5),
        stop("ybus", "轉乘", 25.01, 121.5)
      ], "weekday" => { trips: [ [ 8 * 60 + 5, 8 * 60 + 15 ] ] }),
      route("metro", "捷運", "metro", [
        stop("ymetro", "轉乘", 25.01, 121.5),
        stop("z", "迄站", 25.02, 121.5)
      ], "weekday" => { headways: [ { start: 6 * 60, end: 23 * 60, every: 5, ride: [ 10 ] } ] })
    ])
    results = search(graph, point(25.0, 121.5, "起站"), point(25.02, 121.5, "迄站"), Time.zone.local(2026, 10, 26, 8, 0, 0))
    earliest = results.find { |item| item["profile"] == "earliest" }
    fewer = results.find { |item| item["profile"] == "fewer_transfers" }

    assert_equal %w[接駁 捷運], earliest["legs"].select { |leg| leg["kind"] == "ride" }.map { |leg| leg["name"] }
    assert_equal [ "直達公車" ], fewer["legs"].select { |leg| leg["kind"] == "ride" }.map { |leg| leg["name"] }
    assert earliest["duration_minutes"] < fewer["duration_minutes"]
  end

  test "lists each rail train and its times on the ride" do
    graph = graph_with([
      route("local", "區間車", "rail", [
        stop("a", "甲站", 25.0, 121.5),
        stop("b", "乙站", 25.02, 121.5)
      ], "weekday" => { trips: [
        { train: "133", times: [ 8 * 60, 8 * 60 + 20 ] },
        { train: "135", times: [ 9 * 60, 9 * 60 + 20 ] }
      ] })
    ])
    ride = search(graph, point(25.0, 121.5, "甲站"), point(25.02, 121.5, "乙站"), Time.zone.local(2026, 10, 26, 7, 50, 0))
      .first["legs"].find { |leg| leg["kind"] == "ride" }

    assert_equal "133", ride["train_number"]
    assert_equal [ "甲站", "乙站" ], ride["stops"].map { |stop| stop["name"] }
    assert_equal %w[133 135], ride["departures"].map { |row| row["train_number"] }
    assert ride["departures"].first["chosen"]
  end

  test "lists headway departures so the rider can pick another trip" do
    graph = graph_with([
      route("blue", "藍線", "metro", [
        stop("a", "甲", 25.0, 121.5),
        stop("b", "乙", 25.03, 121.5)
      ], "weekday" => { headways: [ { start: 8 * 60, end: 9 * 60, every: 10, ride: [ 4 ] } ] })
    ])
    ride = search(graph, point(25.0, 121.5, "甲"), point(25.03, 121.5, "乙"), Time.zone.local(2026, 10, 26, 8, 0, 0))
      .first["legs"].find { |leg| leg["kind"] == "ride" }

    assert_operator ride["departures"].length, :>=, 2
    assert_equal "08:00", Time.zone.parse(ride["departures"].first["board_at"]).strftime("%H:%M")
    assert ride["departures"].first["chosen"]
    assert_equal "08:10", Time.zone.parse(ride["departures"].second["board_at"]).strftime("%H:%M")
  end

  test "offers another route after hiding the first itinerary's lines" do
    graph = graph_with([
      route("fast", "快線", "bus", [
        stop("x", "起站", 25.0, 121.5),
        stop("z", "迄站", 25.03, 121.5)
      ], "weekday" => { trips: [ [ 8 * 60, 8 * 60 + 20 ] ] }),
      route("slow", "慢線", "bus", [
        stop("x", "起站", 25.0, 121.5),
        stop("z", "迄站", 25.03, 121.5)
      ], "weekday" => { trips: [ [ 8 * 60 + 5, 8 * 60 + 40 ] ] })
    ])
    results = search(graph, point(25.0, 121.5, "起站"), point(25.03, 121.5, "迄站"), Time.zone.local(2026, 10, 26, 7, 50, 0))
    names = results.map { |item| item["legs"].find { |leg| leg["kind"] == "ride" }["name"] }

    assert_includes names, "快線"
    assert_includes names, "慢線"
    assert results.any? { |item| item["profile"] == "alternate" }
  end

  test "collapses consecutive TRA line hops into one 台鐵 leg with full geometry" do
    graph = graph_with([
      route("tra:western_trunk_south:forward", "縱貫線（南段）", "rail", [
        stop("a", "臺南", 23.0, 120.2),
        stop("b", "嘉義", 23.5, 120.4)
      ], "weekday" => { trips: [ { train: "122", times: [ 8 * 60, 8 * 60 + 40 ] } ] }),
      route("tra:coastal_east:forward", "臺東線", "rail", [
        stop("b2", "嘉義", 23.5, 120.4),
        stop("c", "花蓮", 24.0, 121.6)
      ], "weekday" => { trips: [ { train: "122", times: [ 8 * 60 + 45, 8 * 60 + 180 ] } ] })
    ])
    # Force a transfer walk between the two rail patterns via nearby stops.
    # Same-name hubs within transfer distance get a footpath from the compiler.
    itinerary = search(
      graph,
      point(23.0, 120.2, "臺南"),
      point(24.0, 121.6, "花蓮"),
      Time.zone.local(2026, 10, 26, 7, 50, 0)
    ).first

    rides = itinerary["legs"].select { |leg| leg["kind"] == "ride" }
    assert_equal 1, rides.length, rides.map { |leg| leg["name"] }.inspect
    assert_equal "台鐵", rides.first["name"]
    assert_operator rides.first["geometry"].length, :>=, 2
    refute_includes rides.map { |leg| leg["name"] }, "縱貫線（南段）"
    refute_includes rides.map { |leg| leg["name"] }, "臺東線"
  end

  test "still offers highway coach when HSR is the fastest trunk" do
    # Far enough that RAPTOR treats the coach as a long-haul trunk (>90 min).
    south = 25.0 - (280_000.0 / 111_320)
    graph = graph_with([
      route("hsr", "台灣高鐵", "hsr", [
        stop("n", "台北", 25.0, 121.5),
        stop("s", "左營", south, 121.5)
      ], "weekday" => { trips: [ [ 8 * 60, 8 * 60 + 100 ] ] }),
      {
        id: "inter_city_999",
        name: "國道客運",
        mode: "bus",
        stops: [
          stop("n", "台北", 25.0, 121.5),
          stop("s", "高雄", south, 121.5)
        ],
        services: { "weekday" => { trips: [ [ 8 * 60, 8 * 60 + 280 ] ] } }
      }
    ])
    results = search(graph, point(25.0, 121.5, "台北"), point(south, 121.5, "高雄"), Time.zone.local(2026, 10, 26, 7, 40, 0))
    modes = results.flat_map { |item| item["legs"].select { |leg| leg["kind"] == "ride" }.map { |leg| leg["mode"] } }.uniq
    names = results.flat_map { |item| item["legs"].select { |leg| leg["kind"] == "ride" }.map { |leg| leg["name"] } }

    assert_includes modes, "hsr"
    assert_includes modes, "bus"
    assert_includes names, "國道客運"
    assert results.any? { |item| item["profile"] == "coach" }
  end

  test "offers a later trip when nothing runs in the first three hours" do
    graph = graph_with([
      route("local", "區間車", "rail", [
        stop("a", "甲站", 25.0, 121.5),
        stop("b", "乙站", 25.05, 121.5)
      ], "weekday" => { trips: [ { train: "201", times: [ 14 * 60, 14 * 60 + 25 ] } ] })
    ])
    router = Transit::Itinerary::Router.new(
      graph,
      origin: point(25.0, 121.5, "甲站"),
      destination: point(25.05, 121.5, "乙站"),
      depart_at: Time.zone.local(2026, 10, 26, 8, 0, 0)
    )
    itinerary = router.call.first

    assert_equal "這段時間沒有班車，以下是當天較晚的替代路線。", router.notice
    assert itinerary["later"]
    assert_equal "201", itinerary["legs"].find { |leg| leg["kind"] == "ride" }["train_number"]
  end

  test "walks when the two points are close and no transit fits" do
    graph = Transit::Itinerary::Graph.empty
    origin = point(25.0, 121.5, "甲")
    destination = point(25.0 + (400.0 / 111_320), 121.5, "乙")
    itinerary = Transit::Itinerary::Router.new(graph, origin:, destination:, depart_at: MONDAY).call.first

    assert_equal "walk", itinerary["profile"]
    assert_equal "步行", itinerary["legs"].first["name"]
  end

  test "plans island trips with ferry outside the O-D box and a flight alternate" do
    graph = graph_with([
      route("rail", "縱貫線", "rail", [
        stop("tpe", "台北", 25.05, 121.52, "rail"),
        stop("khh", "高雄", 22.64, 120.30, "rail")
      ], "weekday" => { trips: [ [ 8 * 60, 12 * 60 ] ] }),
      route("ferry", "高雄－馬公渡輪", "ferry", [
        stop("pier", "新濱碼頭", 22.6405, 120.3005, "ferry"),
        stop("magong_pier", "馬公商港", 23.5636, 119.5641, "ferry")
      ], "daily" => { trips: [ [ 13 * 60, 18 * 60 ] ] }),
      route("flight", "松山－馬公", "flight", [
        stop("tsa", "台北松山機場", 25.0505, 121.5205, "flight"),
        stop("mzg", "澎湖馬公機場", 23.5640, 119.5650, "flight")
      ], "daily" => { trips: [ [ 9 * 60, 10 * 60 ] ] })
    ])

    results = search(
      graph,
      point(25.05, 121.52, "台北車站"),
      point(23.5636, 119.5641, "馬公"),
      Time.zone.local(2026, 10, 26, 7, 30, 0)
    )
    modes = results.flat_map { |item|
      item["legs"].select { |leg| leg["kind"] == "ride" }.map { |leg| leg["mode"] }
    }.uniq

    assert_includes modes, "flight"
    assert_includes modes, "ferry"
  end

  test "round trips a graph through json" do
    graph = graph_with([
      route("blue", "藍線", "metro", [
        stop("a", "甲", 25.0, 121.5),
        stop("b", "乙", 25.02, 121.5)
      ], "daily" => { trips: [ [ 10 * 60, 10 * 60 + 12 ] ] })
    ])
    path = Rails.root.join("tmp/itinerary_graph_#{SecureRandom.hex(4)}.json")
    graph.write(path)
    loaded = Transit::Itinerary::Graph.load_file(path)
    itinerary = search(loaded, point(25.0, 121.5, "甲"), point(25.02, 121.5, "乙"), Time.zone.local(2026, 10, 24, 9, 50, 0)).first
    assert_equal "藍線", itinerary["legs"].first["name"]
  ensure
    FileUtils.rm_f(path) if path
  end

  test "reaches a peak far from every stop by riding then hiking" do
    graph = graph_with([
      route("local", "區間車", "rail", [
        stop("a", "甲站", 25.0, 121.5),
        stop("b", "登山口", 25.2, 121.5)
      ], "weekday" => { trips: [ [ 8 * 60, 8 * 60 + 20 ] ] })
    ])
    # ~7 km from the trailhead stop: beyond the 6 km wide search, so only a farther tier finds it.
    peak = point(25.2 + 0.063, 121.5, "某某主峰").merge("types" => [ "peak" ])
    results = search(graph, point(25.0, 121.5, "甲站"), peak, MONDAY)

    itinerary = results.find { |item| item["legs"].any? { |leg| leg["kind"] == "ride" } }
    assert itinerary, "expected a ride plus a hike"
    last = itinerary["legs"].last
    assert last["hike"]
    refute last["shuttle"]
    assert_operator last["minutes"], :>, 120
    refute(results.any? { |item| item["profile"] == "shuttle" })
  end

  test "never joins two islands with a taxi" do
    graph = graph_with([
      route("local", "區間車", "rail", [ stop("a", "甲", 25.0, 121.5), stop("b", "乙", 25.2, 121.5) ], "weekday" => { trips: [ [ 8 * 60, 8 * 60 + 20 ] ] })
    ])
    # 金門 is far from any stop and across the strait from the mainland line.
    results = search(graph, point(24.43, 118.32, "金城"), point(25.2, 121.5, "乙"), MONDAY)

    assert_empty results
  end

  test "falls back to a taxi to the trailhead stop and a hike when nothing connects to a peak" do
    graph = graph_with([
      route("local", "區間車", "rail", [ stop("a", "甲", 25.0, 121.5), stop("b", "登山口", 25.1, 121.5) ], "date_2030-01-01" => { trips: [ [ 8 * 60, 8 * 60 + 20 ] ] })
    ])
    peak = point(25.1 + 0.045, 121.5, "某某山").merge("types" => [ "peak" ])
    results = search(graph, point(25.0, 121.5, "甲"), peak, MONDAY, allow_taxi: true)

    assert_equal 1, results.size
    legs = results.first["legs"]
    assert legs.first["shuttle"]
    assert legs.last["hike"]
    assert_equal "登山口", legs.last["from"]["name"]
  end

  test "an evening search catches the next morning's headway service" do
    graph = graph_with([
      route("ferry", "渡輪", "ferry", [ stop("a", "東港", 22.46, 120.45, "ferry"), stop("b", "琉球", 22.34, 120.37, "ferry") ],
            "daily" => { headways: [ { start: 7 * 60, end: 17 * 60, every: 30, ride: [ 30 ] } ] })
    ])
    results = search(graph, point(22.46, 120.45, "東港"), point(22.34, 120.37, "琉球"), Time.zone.parse("2026-12-07T22:30"))

    ride = results.find { |item| item["legs"].any? { |leg| leg["kind"] == "ride" } }
    assert ride, "expected the 07:00 boat"
    assert_equal "2026-12-08T07:00", ride["legs"].find { |leg| leg["kind"] == "ride" }["board_at"][0, 16]
  end

  test "looks at the next days when the line only runs on some weekdays" do
    graph = graph_with([
      route("flight", "航班", "flight", [ stop("a", "甲機場", 25.0, 121.5, "flight"), stop("b", "乙機場", 25.3, 121.5, "flight") ],
            "dow_5" => { trips: [ [ 10 * 60, 10 * 60 + 40 ] ] })
    ])
    router = Transit::Itinerary::Router.new(graph, origin: point(25.0, 121.5, "甲機場"), destination: point(25.3, 121.5, "乙機場"), depart_at: MONDAY)
    results = router.call

    ride = results.find { |item| item["legs"].any? { |leg| leg["kind"] == "ride" } }
    assert ride, "expected the Friday flight"
    assert ride["depart_at"].start_with?("2026-10-30"), ride["depart_at"]
    assert_includes router.notice, "10/30"
  end

  def graph_with(patterns)
    Transit::Itinerary::Compiler.build(patterns:)
  end

  def route(id, name, mode, stops, services)
    { id:, name:, mode:, stops:, services: }
  end

  def stop(key, name, lat, lon, kind = "metro")
    { key:, name:, lat:, lon:, kind: }
  end

  def point(lat, lon, name)
    { "name" => name, "lat" => lat, "lon" => lon }
  end

  def search(graph, origin, destination, depart_at, **opts)
    Transit::Itinerary::Router.new(graph, origin:, destination:, depart_at:, **opts).call
  end

  def notice_for(graph, origin, destination, depart_at, **opts)
    router = Transit::Itinerary::Router.new(graph, origin:, destination:, depart_at:, **opts)
    router.call
    router.notice
  end

  test "decorates walk legs with street-following geometry" do
    graph = graph_with([
      route("blue", "藍線", "metro", [
        stop("a", "甲", 25.0, 121.5),
        stop("b", "乙", 25.03, 121.5)
      ], "weekday" => { headways: [ { start: 6 * 60, end: 23 * 60, every: 6, ride: [ 4 ] } ] })
    ])
    origin = { "name" => "出發", "lat" => 25.0 - (300.0 / 111_320), "lon" => 121.5 }
    Transit::Itinerary::StreetPath.fetcher = ->(_profile, from_lat, from_lon, to_lat, to_lon) {
      {
        "geometry" => [ [ from_lat, from_lon ], [ (from_lat + to_lat) / 2.0, (from_lon + to_lon) / 2.0 + 0.0004 ], [ to_lat, to_lon ] ],
        "meters" => 380.0
      }
    }

    itinerary = search(graph, origin, point(25.03, 121.5, "乙"), MONDAY).first
    walk = itinerary["legs"].find { |leg| leg["kind"] == "walk" }
    assert walk
    assert_operator walk["geometry"].length, :>, 2
    assert_equal 380.0, walk["path_meters"]
    # Walk legs must be routed on the foot (sidewalk) profile, not driving.
    assert_equal "foot", walk["street_profile"]
  ensure
    Transit::Itinerary::StreetPath.fetcher = nil
  end

  test "normalize_modes ignores unknown modes and treats all/none as no filter" do
    assert_nil Transit::Itinerary::Router.normalize_modes(nil)
    assert_nil Transit::Itinerary::Router.normalize_modes("")
    assert_nil Transit::Itinerary::Router.normalize_modes(Transit::Itinerary::Router::MODES)
    assert_equal %w[metro bus], Transit::Itinerary::Router.normalize_modes("metro, bus ,teleport")
    assert_equal %w[rail], Transit::Itinerary::Router.normalize_modes([ "rail", "rail" ])
  end

  test "only rides the transport modes the rider prefers" do
    graph = graph_with([
      route("blue", "藍線", "metro", [
        stop("a", "甲", 25.0, 121.5),
        stop("b", "乙", 25.03, 121.5)
      ], "weekday" => { headways: [ { start: 6 * 60, end: 23 * 60, every: 6, ride: [ 12 ] } ] }),
      {
        id: "bus_1", name: "1路", mode: "bus",
        stops: [ stop("a", "甲", 25.0, 121.5, "bus"), stop("b", "乙", 25.03, 121.5, "bus") ],
        services: { "weekday" => { headways: [ { start: 6 * 60, end: 23 * 60, every: 10, ride: [ 20 ] } ] } }
      }
    ])
    origin = point(25.0, 121.5, "甲")
    destination = point(25.03, 121.5, "乙")
    ride_modes = ->(results) {
      results.flat_map { |item| item["legs"].select { |leg| leg["kind"] == "ride" }.map { |leg| leg["mode"] } }.uniq
    }

    both = Transit::Itinerary::Router.new(graph, origin:, destination:, depart_at: MONDAY).call
    assert_includes ride_modes.call(both), "metro"

    bus_only = Transit::Itinerary::Router.new(graph, origin:, destination:, depart_at: MONDAY, modes: %w[bus]).call
    assert_equal [ "bus" ], ride_modes.call(bus_only)

    metro_only = Transit::Itinerary::Router.new(graph, origin:, destination:, depart_at: MONDAY, modes: "metro").call
    assert_equal [ "metro" ], ride_modes.call(metro_only)
  end

  test "keeps the straight chord when the street path lookup is slower than the budget" do
    graph = graph_with([
      route("blue", "藍線", "metro", [
        stop("a", "甲", 25.0, 121.5),
        stop("b", "乙", 25.03, 121.5)
      ], "weekday" => { headways: [ { start: 6 * 60, end: 23 * 60, every: 6, ride: [ 4 ] } ] })
    ])
    origin = { "name" => "出發", "lat" => 25.0 - (300.0 / 111_320), "lon" => 121.5 }
    Transit::Itinerary::StreetPath.fetcher = ->(*) { sleep 0.6; nil }

    silence = Transit::Itinerary::Router::STREET_PATH_BUDGET
    Transit::Itinerary::Router.send(:remove_const, :STREET_PATH_BUDGET)
    Transit::Itinerary::Router.const_set(:STREET_PATH_BUDGET, 0.05)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    itinerary = search(graph, origin, point(25.03, 121.5, "乙"), MONDAY).first
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    assert_operator elapsed, :<, 0.5
    assert itinerary["legs"].find { |leg| leg["kind"] == "walk" }
  ensure
    Transit::Itinerary::StreetPath.fetcher = nil
    Transit::Itinerary::Router.send(:remove_const, :STREET_PATH_BUDGET)
    Transit::Itinerary::Router.const_set(:STREET_PATH_BUDGET, silence)
  end

  test "lists every stop on a ride with coordinates, with times only for timetable trips" do
    graph = graph_with([
      route("blue", "藍線", "metro", [
        stop("a", "甲", 25.0, 121.5),
        stop("m", "中", 25.015, 121.5),
        stop("b", "乙", 25.03, 121.5)
      ], "weekday" => { headways: [ { start: 6 * 60, end: 23 * 60, every: 6, ride: [ 2, 2 ] } ] })
    ])
    ride = search(graph, point(25.0, 121.5, "甲"), point(25.03, 121.5, "乙"), MONDAY).first["legs"].find { |leg| leg["kind"] == "ride" }

    assert_equal %w[甲 中 乙], ride["stops"].map { |stop| stop["name"] }
    assert ride["stops"].all? { |stop| stop["lat"].is_a?(Float) && stop["lon"].is_a?(Float) }
    assert ride["stops"].none? { |stop| stop.key?("time") }
  end

  test "a transfer too long to walk becomes a shuttle without a sidewalk path" do
    # 馬公商港 → 馬公機場 style hop: ~9 km apart, linked by an explicit transfer.
    graph = Transit::Itinerary::Compiler.build(
      patterns: [
        { id: "ferry_1", name: "渡輪", mode: "ferry",
          stops: [ stop("a", "起碼頭", 23.0, 119.0, "ferry"), stop("b", "馬公商港", 23.5636, 119.5641, "ferry") ],
          services: { "daily" => { trips: [ [ 8 * 60, 9 * 60 ] ], headways: [] } } },
        { id: "flight_1", name: "飛機", mode: "flight",
          stops: [ stop("c", "馬公機場", 23.5604, 119.6294 + 0.07, "flight"), stop("d", "遠方機場", 25.0, 121.5, "flight") ],
          services: { "daily" => { trips: [ [ 11 * 60, 12 * 60 ] ], headways: [] } } }
      ],
      transfers: [ { from_key: "b", to_key: "c", minutes: 25 } ]
    )

    results = search(graph, point(23.0, 119.0, "起碼頭"), point(25.0, 121.5, "遠方機場"), Time.zone.local(2026, 10, 26, 7, 0, 0), allow_taxi: true)
    leg = results.flat_map { |item| item["legs"] }.find { |l| l["kind"] == "walk" && l["shuttle"] }
    assert leg, "expected the long transfer to be marked as a shuttle"

    assert_equal I18n.t("map.itinerary.shuttle"), leg["name"]
    assert_nil leg["street_profile"]

    without = search(graph, point(23.0, 119.0, "起碼頭"), point(25.0, 121.5, "遠方機場"), Time.zone.local(2026, 10, 26, 7, 0, 0))
    refute(without.flat_map { |item| item["legs"] }.any? { |l| l["shuttle"] })
  end

  test "keeps offering other routes beyond the first alternative" do
    lines = %w[A B C D].each_with_index.map do |id, index|
      route(id.downcase, "#{id}線", "metro", [
        stop("a", "甲", 25.0, 121.5),
        stop("b", "乙", 25.03, 121.5)
      ], "weekday" => { headways: [ { start: 6 * 60, end: 23 * 60, every: 6, ride: [ 10 + index * 3 ] } ] })
    end
    results = search(graph_with(lines), point(25.0, 121.5, "甲"), point(25.03, 121.5, "乙"), MONDAY)
    names = results.flat_map { |item| item["legs"].select { |leg| leg["kind"] == "ride" }.map { |leg| leg["name"] } }.uniq

    assert_operator names.size, :>=, 3, "expected several distinct lines, got #{names.inspect}"
  end
end
