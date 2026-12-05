# frozen_string_literal: true

require "test_helper"

class FlightScheduleCatalogTest < ActiveSupport::TestCase
  Catalog = Transit::FlightScheduleCatalog

  test "maps weekday masks to calendar codes" do
    assert_equal "daily", Catalog.calendar_for("一二三四五六日")
    assert_equal "dow_13567", Catalog.calendar_for("一‥三‥五六日")
    assert_equal "dow_5", Catalog.calendar_for("‥‥‥‥五‥‥")
    assert_equal "dow_124567", Catalog.calendar_for("一二‥四五六日")
  end

  test "rejects malformed day masks" do
    assert_raises(ArgumentError) { Catalog.calendar_for("一二三") }
    assert_raises(ArgumentError) { Catalog.calendar_for("‥‥‥‥‥‥‥") }
  end

  test "loads December timetable trips per route and direction" do
    trips = Catalog.fetch("mandarin_tsa_knh")[:trips]
    assert trips.any? { |trip|
      trip[:calendar] == "dow_124567" && trip[:direction] == "forward" && trip[:times] == [ "16:50", "17:55" ]
    }
    assert_includes trips.map { |trip| trip[:direction] }, "reverse"
    assert_equal "AE-1275", trips.find { |trip| trip[:times] == [ "16:50", "17:55" ] }[:flight]
  end

  test "leaves out special-date-only flights" do
    # AE-2063 is marked 僅飛12/24-31 in the December timetable.
    trips = Catalog.fetch("mandarin_tsa_knh")[:trips]
    refute trips.any? { |trip| trip[:times] == [ "09:10", "10:30" ] }
  end

  test "every route has an operator, airports and a source note" do
    Catalog.routes.each_value do |entry|
      assert Catalog.airline(entry[:airline]), "missing airline for #{entry[:name]}"
      assert Catalog.airport(entry[:from]), "missing airport #{entry[:from]}"
      assert Catalog.airport(entry[:to]), "missing airport #{entry[:to]}"
      assert_includes entry[:source], Catalog::NOTE
    end
  end

  test "terminal falls back to the airfield point and otherwise gives the passenger terminal" do
    hualien = Transit::FlightScheduleCatalog.airport("hun")
    terminal = Transit::FlightScheduleCatalog.terminal("hun")
    # The aerodrome point was ~5 km from the terminal; the stop must use the terminal.
    assert_equal 24.0257, terminal[:lat]
    assert_operator Transit::Itinerary::Geometry.meters(hualien[:lat], hualien[:lon], terminal[:lat], terminal[:lon]), :>, 3_000

    kinmen = Transit::FlightScheduleCatalog.airport("knh")
    assert_equal({ lat: kinmen[:lat], lon: kinmen[:lon] }, Transit::FlightScheduleCatalog.terminal("knh"))
    assert_nil Transit::FlightScheduleCatalog.terminal("nope")
  end
end
