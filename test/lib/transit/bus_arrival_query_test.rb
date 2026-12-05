# frozen_string_literal: true

require "test_helper"

class TransitBusArrivalQueryTest < ActiveSupport::TestCase
  class FakeClient
    def initialize(rows)
      @rows = rows
    end

    def configured?
      true
    end

    def get_json(path, query: {})
      @last_path = path
      @last_query = query
      @rows
    end

    attr_reader :last_path, :last_query
  end

  test "returns sorted ETA rows for a stop uid" do
    client = FakeClient.new([
      {
        "RouteName" => { "Zh_tw" => "12" },
        "Direction" => 0,
        "EstimateTime" => 600,
        "StopStatus" => 0,
        "StopUID" => "TAO1271",
        "DestinationStopName" => { "Zh_tw" => "中壢" },
        "RouteUID" => "TAO12"
      },
      {
        "RouteName" => { "Zh_tw" => "208A" },
        "Direction" => 1,
        "EstimateTime" => 120,
        "StopStatus" => 0,
        "StopUID" => "TAO1271",
        "RouteUID" => "TAO2081"
      }
    ])

    payload = Transit::BusArrivalQuery.new(
      city_id: "Taoyuan",
      stop_uid: "TAO1271",
      client: client
    ).call

    assert_equal 2, payload[:arrivals].length
    assert_equal "208A", payload[:arrivals].first[:route_name]
    assert_equal 120, payload[:arrivals].first[:estimate_seconds]
    assert_equal 2.0, payload[:arrivals].first[:estimate_minutes]
    assert_includes client.last_path, "City/Taoyuan"
    assert_includes client.last_query["$filter"], "StopUID eq 'TAO1271'"
  end

  test "uses InterCity path for highway buses" do
    client = FakeClient.new([])
    Transit::BusArrivalQuery.new(city_id: "InterCity", stop_uid: "THB123", client: client).call
    assert_equal "v2/Bus/EstimatedTimeOfArrival/InterCity", client.last_path
  end

  test "Greater Taipei stop board reads keyless GetEstimateTime blob" do
    Rails.cache.clear
    blob = {
      "BusInfo" => [
        { "RouteID" => 101, "StopID" => 186099, "EstimateTime" => "900", "GoBack" => "0" },
        { "RouteID" => 102, "StopID" => 1, "EstimateTime" => "300", "GoBack" => "1" },
        { "RouteID" => 103, "StopID" => 2, "EstimateTime" => "60", "GoBack" => "0" }
      ]
    }.to_json

    payload = Transit::BusArrivalQuery.new(
      city_id: "NewTaipei",
      stop_uid: "NWT186099",
      stop_uids: %w[NWT186099 NWT1],
      route_names: %w[8 923],
      client: FakeClient.new([]),
      blob_fetcher: ->(_feed, _file) { blob },
      route_index: { "101" => "new_taipei_8", "102" => "new_taipei_923", "103" => "new_taipei_999" },
      routes: [
        { "id" => "new_taipei_8", "ref" => "8", "city_id" => "NewTaipei" },
        { "id" => "new_taipei_923", "ref" => "923", "city_id" => "NewTaipei" },
        { "id" => "new_taipei_999", "ref" => "999", "city_id" => "NewTaipei" }
      ]
    ).call

    assert_equal %w[923 8], payload[:arrivals].map { |row| row[:route_name] }
    assert_equal 300, payload[:arrivals].first[:estimate_seconds]
  end

  test "returns empty payload without stop uid" do
    payload = Transit::BusArrivalQuery.new(city_id: "Taoyuan", stop_uid: "", client: FakeClient.new([])).call
    assert_equal [], payload[:arrivals]
    assert_equal "missing_stop", payload[:error]
  end

  test "maps blob status codes for not-departed / off-service stops" do
    Rails.cache.clear
    blob = {
      "BusInfo" => [
        { "RouteID" => 55, "StopID" => 1, "EstimateTime" => "-1", "GoBack" => "2" },
        { "RouteID" => 55, "StopID" => 1, "EstimateTime" => "-4", "GoBack" => "2" },
        { "RouteID" => 55, "StopID" => 1, "EstimateTime" => "-3", "GoBack" => "3" }
      ]
    }.to_json

    payload = Transit::BusArrivalQuery.new(
      city_id: "Taipei",
      stop_uid: "TPE1",
      client: FakeClient.new([]),
      blob_fetcher: ->(_feed, _file) { blob },
      route_index: { "55" => "taipei_green_11" },
      routes: [ { "id" => "taipei_green_11", "ref" => "綠11", "city_id" => "Taipei" } ]
    ).call

    statuses = payload[:arrivals].map { |row| row[:stop_status] }
    assert_includes statuses, 1
    assert_includes statuses, 4
    assert_includes statuses, 3
  end
end
