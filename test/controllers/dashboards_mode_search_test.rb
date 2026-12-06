# frozen_string_literal: true

require "test_helper"

class DashboardsModeSearchTest < ActionDispatch::IntegrationTest
  test "only the bus page renders the bus stop search dropdown" do
    get bus_map_path
    assert_select "#layer-search"
    assert_select "#stop-search"

    [ root_path, ferry_map_path, flight_map_path ].each do |path|
      get path
      assert_response :success
      assert_select "#layer-search"
      assert_select "#stop-search", count: 0
    end
  end

  test "each page has its own search placeholder" do
    placeholders = {
      root_path => "站名",
      bus_map_path => "站牌",
      ferry_map_path => "碼頭",
      flight_map_path => "機場"
    }

    placeholders.each do |path, word|
      get path
      assert_select "#layer-search[placeholder*='#{word}']"
    end
  end

  test "bike page searches bike stations instead of the generic layer search" do
    get bike_map_path

    assert_response :success
    assert_select "#layer-search", count: 0
    assert_select "#stop-search", count: 0
    assert_select "#bike-search[data-map-target='youbikeSearchInput']", count: 1
  end

  test "report, share and street view buttons live in the left panel" do
    get root_path

    assert_response :success
    assert_select ".map-sidebar-actions button[data-action='click->map#openProblemReport']"
    assert_select ".map-sidebar-actions button[data-tool='share'][data-action='click->map#openShare']"
    assert_select ".map-sidebar-actions button[data-tool='street-view'][data-action='click->map#toggleStreetViewPickMode']"
  end

  test "time panel only appears on route lookup pages" do
    get plan_map_path
    assert_select ".time-scrubber", count: 0

    get bus_map_path
    assert_select ".time-scrubber", count: 1
  end

  test "plan page offers every transport mode as a preference" do
    get plan_map_path

    assert_response :success
    Transit::Itinerary::Router::MODES.each do |mode|
      assert_select ".itinerary-modes input[type=checkbox][value='#{mode}'][data-map-target='itineraryMode']"
    end
  end

  test "plan page disables planning until places are picked from the list" do
    get plan_map_path

    assert_response :success
    assert_select "button.itinerary-planner__plan[disabled][data-map-target='itineraryPlanButton']"
    assert_select "[data-map-target='itineraryFareButton']", count: 0
  end

  test "plan page lets riders add stops with a stay time" do
    get plan_map_path

    assert_response :success
    assert_select "[data-map-target='itineraryStops']"
    assert_select "button[data-map-target='itineraryViaAdd'][data-action='click->map#addItineraryVia']"
    assert_select "template[data-map-target='itineraryViaTemplate']"
    assert_select "ol[data-map-target='itineraryTrip']"
    assert_includes response.body, 'data-role="stop-stay"'
    assert_includes response.body, 'data-role="stop-place"'
    assert_match(/click-(>|&gt;)map#pickItineraryStop/, response.body)
  end

  test "the sidebar has a freeway traffic toggle" do
    get plan_map_path

    assert_response :success
    assert_select ".map-sidebar-actions button[data-tool='traffic'][data-action='click->map#toggleTraffic']"
  end
end
