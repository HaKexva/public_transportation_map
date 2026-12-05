# frozen_string_literal: true

require "test_helper"

class FaresTest < ActionDispatch::IntegrationTest
  setup do
    @graph = Transit::Itinerary::Compiler.build(patterns: [ {
      id: "taipei_metro:BL:0",
      name: "測試捷運",
      mode: "metro",
      stops: [
        { key: "a", name: "票價起站", lat: 25.05, lon: 121.50, kind: "metro" },
        { key: "b", name: "票價迄站", lat: 25.08, lon: 121.50, kind: "metro" }
      ],
      services: { "daily" => { trips: [ [ 8 * 60, 8 * 60 + 12 ] ], headways: [] } }
    } ])
    Transit::Itinerary::Graph.override = @graph
  end

  teardown do
    Transit::Itinerary::Graph.clear_override!
  end

  test "fare page offers transport mode preferences" do
    get fare_plan_path

    assert_response :success
    assert_select "input[type=checkbox][data-fare-target='mode']", count: Transit::Itinerary::Router::MODES.size - 1
  end

  test "fare page renders the lookup form with passenger types and payment" do
    get fare_plan_path

    assert_response :success
    assert_select "[data-controller='fare']"
    assert_select "input[name='passenger']", count: 5
    assert_select "input[name='payment'][value='card']"
    assert_select "input[name='payment'][value='cash']"
    assert_select "[data-fare-target='origin']"
    assert_select "[data-fare-target='destination']"
    assert_select "a[href='#{plan_map_path}']"
    # Cannot be sent until both places are picked from the dropdown.
    assert_select "button[type='submit'][disabled][data-fare-target='submit']"
  end

  test "fare page keeps the left panel with title, toggles and page tabs" do
    get fare_plan_path

    assert_response :success
    assert_select ".fare-layout > aside.fare-sidebar" do
      assert_select ".locale-toggle"
      assert_select ".theme-toggle"
      assert_select "nav a", count: 3
      assert_select "a[href='#{plan_map_path}']", text: "規劃路線"
      assert_select "a[href='#{root_path}']", text: "查詢線路"
      assert_select "a[href='#{fare_path}'][aria-current='page']", text: "查詢票價"
    end
    # The form lives beside the panel, not inside it.
    assert_select ".fare-layout > main.fare-main [data-controller='fare']"
    assert_select "aside.fare-sidebar [data-controller='fare']", count: 0
  end

  test "fare hub lists every transport mode and the planner lookup" do
    get fare_path

    assert_response :success
    Transit::FareLookup::MODES.each do |mode|
      assert_select "nav.fare-hub a[href='#{fare_mode_path(mode)}']"
    end
    assert_select "nav.fare-hub a[href='#{fare_plan_path}']"
    assert_select ".fare-layout > aside.fare-sidebar a[href='#{fare_path}'][aria-current='page']"
  end

  test "a mode page has one searchable dropdown per step" do
    get fare_mode_path("bus")

    assert_response :success
    assert_select "[data-controller='fare-lookup']"
    assert_select "input[role='combobox'][data-fare-lookup-target='input']", count: 5
    assert_select "[data-step='origin'] input[disabled]"
    assert_select "a.fare-back[href='#{fare_path}']"
  end

  test "choices api lists airports then only the ones connected to the origin" do
    get api_fare_lookup_choices_path, params: { mode: "flight", step: "origin" }
    assert_response :success
    codes = response.parsed_body["choices"].map { |choice| choice["value"] }
    assert_includes codes, "TSA"

    get api_fare_lookup_choices_path, params: { mode: "flight", step: "destination", origin: "TSA" }
    destinations = response.parsed_body["choices"].map { |choice| choice["value"] }
    assert_includes destinations, "TTT"
    refute_includes destinations, "TSA"
  end

  test "quote api only prices an airline from data, otherwise says unavailable" do
    get api_fare_lookup_quote_path, params: { mode: "flight", origin: "TSA", destination: "TTT" }

    assert_response :success
    groups = response.parsed_body["groups"]
    assert groups.any?
    assert(groups.all? { |group| group["rows"].any? != (group["unavailable"] == "no_data") })
  end

  test "lookup api rejects unknown modes and steps" do
    get api_fare_lookup_choices_path, params: { mode: "rocket", step: "origin" }
    assert_response :unprocessable_entity

    get api_fare_lookup_choices_path, params: { mode: "tra", step: "route" }
    assert_response :unprocessable_entity
  end

  test "the map page links to the fare page" do
    get plan_map_path

    assert_select "a[href='#{fare_path}']"
  end

  test "api returns a fare breakdown per passenger type and payment" do
    post api_fares_path, params: {
      origin: { query: "票價起站" },
      destination: { query: "票價迄站" },
      depart_at: "2026-10-26T07:50"
    }, as: :json

    assert_response :success
    itinerary = response.parsed_body["itineraries"].first
    breakdown = itinerary["fare_breakdown"]
    assert_equal %w[adult student child senior disabled], breakdown.keys
    assert_equal %w[card cash], breakdown["adult"].keys
    # Metro has no fare table here: the leg is reported as missing, not guessed.
    assert_nil breakdown["adult"]["card"]["total"]
    assert_equal "no_data", breakdown["adult"]["card"]["missing"].first["reason"]
    ride = itinerary["legs"].find { |leg| leg["kind"] == "ride" }
    assert_equal "票價起站", ride["from"]
    assert_nil ride["geometry"]
  end

  test "api rejects unknown places" do
    post api_fares_path, params: {
      origin: { query: "不存在的地方一二三" },
      destination: { query: "票價迄站" }
    }, as: :json

    assert_response :unprocessable_entity
    assert_equal "place_not_found", response.parsed_body["error"]
  end
end
