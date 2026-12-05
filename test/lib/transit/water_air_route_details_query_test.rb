# frozen_string_literal: true

require "test_helper"

class Transit::WaterAirRouteDetailsQueryTest < ActiveSupport::TestCase
  test "returns ferry operator and headways" do
    payload = Transit::WaterAirRouteDetailsQuery.new(route_id: "cijin_ferry").call

    assert_equal "ferry", payload[:mode]
    assert_equal "高雄市輪船公司", payload[:operator]
    assert_equal "Kaohsiung City Shipping Co.", payload[:operator_en]
    assert_equal 1, payload[:headways].length
    assert_equal 10, payload[:headways].first[:every]
    assert_equal 5, payload[:headways].first[:ride_minutes]
    assert_equal "both", payload[:headways].first[:direction]
  end

  test "returns ferry trips for island lines" do
    payload = Transit::WaterAirRouteDetailsQuery.new(route_id: "green_island_ferry").call

    assert_equal "ferry", payload[:mode]
    assert payload[:trips].length >= 4
    assert_equal "09:00", payload[:trips].first[:dep]
    assert_equal "09:50", payload[:trips].first[:arr]
  end

  test "labels ferry weekday calendars as 平日 not weekday" do
    payload = Transit::WaterAirRouteDetailsQuery.new(route_id: "wangan_jiangjun_ferry").call

    assert payload[:trips].any?
    payload[:trips].each do |trip|
      assert_equal "weekday", trip[:calendar]
      assert_equal "平日", trip[:calendar_label][:zh]
      assert_equal "Weekdays", trip[:calendar_label][:en]
    end
  end

  test "returns flight operator trips and flight numbers" do
    payload = Transit::WaterAirRouteDetailsQuery.new(route_id: "mandarin_tsa_mzg").call

    assert_equal "flight", payload[:mode]
    assert_equal "華信航空", payload[:operator]
    assert_equal "AE", payload[:airline_code]
    assert payload[:trips].any?
    assert payload[:trips].any? { |trip| trip[:flight].to_s.start_with?("AE") }
    assert payload[:trips].all? { |trip| trip[:dep].present? && trip[:arr].present? }
  end

  test "formats flight schedule lines like B7-8721 1015->1120 每日" do
    payload = Transit::WaterAirRouteDetailsQuery.new(route_id: "uni_tsa_ttt").call
    daily = payload[:trips].find { |trip| trip[:flight] == "B7-8721" }
    friday = payload[:trips].find { |trip| trip[:flight] == "B7-8729" }

    assert_equal "B7-8721 1015->1120 每日", daily[:line_zh]
    assert_equal "1015", daily[:dep_compact]
    assert_equal "1120", daily[:arr_compact]
    assert_equal "每日", daily[:calendar_label][:zh]

    assert_equal "B7-8729 1845->1950 僅週五", friday[:line_zh]
    assert_equal "僅週五", friday[:calendar_label][:zh]
    assert_equal "Fri only", friday[:calendar_label][:en]
  end

  test "unknown route returns an error" do
    payload = Transit::WaterAirRouteDetailsQuery.new(route_id: "not_a_route").call
    assert_equal "unknown_route", payload[:error]
  end
end
