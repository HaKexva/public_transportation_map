# frozen_string_literal: true

require "test_helper"

class BikeModeDashboardTest < ActionDispatch::IntegrationTest
  test "bike mode shows public bikes without city picks" do
    get bike_map_url
    assert_response :success
    assert_match(/公共單車|Public bikes|Bikes/, response.body)
    assert_match(/不必再點縣市|no city picker|依地圖視野直接顯示|shown from the current map view/, response.body)
    assert_match(/Moovo/, response.body)
    assert_match(/bike-display-chip/, response.body)
    assert_match(/data-youbike-display="rent"/, response.body)
    assert_match(/data-youbike-display="docks"/, response.body)
    refute_match(/youbike-control/, response.body)
    refute_match(/data-bike-region-id/, response.body)
    refute_match(/oBike/, response.body)
  end
end
