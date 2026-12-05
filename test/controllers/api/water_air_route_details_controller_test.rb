# frozen_string_literal: true

require "test_helper"

class Api::WaterAirRouteDetailsControllerTest < ActionDispatch::IntegrationTest
  test "index returns ferry details" do
    get api_water_air_route_details_url, params: { route_id: "cijin_ferry" }

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal "ferry", body["mode"]
    assert_equal "高雄市輪船公司", body["operator"]
    assert body["headways"].any?
  end

  test "index returns flight details with flight numbers" do
    get api_water_air_route_details_url, params: { route_id: "mandarin_tsa_mzg" }

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal "flight", body["mode"]
    assert_equal "華信航空", body["operator"]
    assert body["trips"].any? { |trip| trip["flight"].to_s.start_with?("AE") }
  end

  test "index returns an error for unknown routes" do
    get api_water_air_route_details_url, params: { route_id: "missing" }

    assert_response :success
    assert_equal "unknown_route", JSON.parse(response.body)["error"]
  end
end
