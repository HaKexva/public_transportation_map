# frozen_string_literal: true

require "test_helper"

class Transit::ItinerarySchoolGateTest < ActiveSupport::TestCase
  SCHOOL = { "name" => "測試大學", "lat" => 25.0170, "lon" => 121.5400 }.freeze

  teardown { Transit::Itinerary::SchoolGate.fetcher = nil }

  test "recognises schools by OSM type or by name, not street names" do
    gate = Transit::Itinerary::SchoolGate
    assert gate.school?({ "name" => "國立臺灣大學" })
    assert gate.school?({ "name" => "建國中學" })
    assert gate.school?({ "name" => "公館國小（大門）" })
    assert gate.school?({ "name" => "某某", "types" => %w[amenity school] })
    assert_not gate.school?({ "name" => "大學路" })
    assert_not gate.school?({ "name" => "台北車站" })
  end

  test "moves a school to the gate nearest the other end" do
    stub_gates([
      node(25.0150, 121.5400, "entrance" => "main"),
      node(25.0190, 121.5400, "entrance" => "yes"),
      node(25.0170, 121.5440, "entrance" => "yes")
    ])
    # Destination is far to the north, and the north gate is far closer than the main gate.
    snapped = Transit::Itinerary::SchoolGate.snap(SCHOOL, toward: { "lat" => 25.0500, "lon" => 121.5400 })

    assert_equal 25.0190, snapped["lat"]
    assert_equal "測試大學（側門）", snapped["name"]
    assert_equal({ "name" => "測試大學", "lat" => 25.0170, "lon" => 121.5400 }, snapped["campus"])
  end

  test "prefers the main gate unless a side gate saves a long walk" do
    stub_gates([
      node(25.0150, 121.5400, "entrance" => "main"),
      node(25.0185, 121.5400, "entrance" => "yes")
    ])
    # The side gate is only ~390 m closer: the main gate wins and is called 大門.
    snapped = Transit::Itinerary::SchoolGate.snap(SCHOOL, toward: { "lat" => 25.0300, "lon" => 121.5400 })

    assert_equal 25.0150, snapped["lat"]
    assert_equal "測試大學（大門）", snapped["name"]
  end

  test "named side gates keep their name and unusable gates are ignored" do
    stub_gates([
      node(25.0180, 121.5400, "barrier" => "gate", "name" => "北側門"),
      node(25.0171, 121.5400, "barrier" => "lift_gate"),
      node(25.0171, 121.5401, "barrier" => "gate", "access" => "private"),
      node(25.0171, 121.5402, "entrance" => "emergency"),
      node(25.0171, 121.5403, "barrier" => "gate", "name" => "教職員宿舍")
    ])
    snapped = Transit::Itinerary::SchoolGate.snap(SCHOOL, toward: { "lat" => 25.0170, "lon" => 121.5405 })

    assert_equal 25.0180, snapped["lat"]
    assert_equal "測試大學（北側門）", snapped["name"]
  end

  test "calls untitled entrances 校門 when no main gate is tagged" do
    stub_gates([ node(25.0190, 121.5400, "entrance" => "yes") ])
    snapped = Transit::Itinerary::SchoolGate.snap(SCHOOL, toward: { "lat" => 25.05, "lon" => 121.54 })

    assert_equal "測試大學（校門）", snapped["name"]
  end

  test "keeps the place when no gate is known or it is not a school" do
    stub_gates([])
    assert_equal SCHOOL, Transit::Itinerary::SchoolGate.snap(SCHOOL, toward: { "lat" => 25.05, "lon" => 121.54 })

    stub_gates([ node(25.0150, 121.5400, "entrance" => "main") ])
    station = { "name" => "台北車站", "lat" => 25.0478, "lon" => 121.5170 }
    assert_equal station, Transit::Itinerary::SchoolGate.snap(station, toward: SCHOOL)
  end

  test "snap_pair sends each school to the gate facing the other" do
    stub_gates([ node(25.0150, 121.5400, "entrance" => "main"), node(25.0190, 121.5400, "entrance" => "yes") ])
    other = { "name" => "對面中學", "lat" => 25.0170, "lon" => 121.5300 }
    origin, destination = Transit::Itinerary::SchoolGate.snap_pair(SCHOOL, other)

    assert origin["gate"]
    assert destination["gate"]
  end

  private

  def stub_gates(elements)
    Transit::Itinerary::SchoolGate.fetcher = ->(_place) { elements }
  end

  def node(lat, lon, tags)
    { "lat" => lat, "lon" => lon, "tags" => tags }
  end
end
