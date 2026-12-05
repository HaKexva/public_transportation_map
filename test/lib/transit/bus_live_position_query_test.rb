# frozen_string_literal: true

require "test_helper"

class Transit::BusLivePositionQueryTest < ActiveSupport::TestCase
  setup do
    @now = ActiveSupport::TimeZone["Taipei"].now
    @route = {
      "id" => "taipei_307",
      "city_id" => "Taipei",
      "name" => "307",
      "ref" => "307",
      "color" => "#2563eb"
    }
    Rails.cache.clear
  end

  test "returns GPS vehicles for Taipei GetBusData near now" do
    vehicles = Transit::BusLivePositionQuery.new(
      at: @now,
      route_ids: [ "taipei_307" ],
      routes: [ @route ],
      route_index: { "15183" => "taipei_307" },
      blob_fetcher: ->(_feed, _file) { blob_payload }
    ).call

    assert_equal 1, vehicles.size
    vehicle = vehicles.first
    assert_equal "bus:taipei_307:409-FY", vehicle[:id]
    assert_equal "409-FY", vehicle[:train_number]
    assert_equal "taipei_307", vehicle[:route_id]
    assert_equal "bus", vehicle[:system_id]
    assert_equal "tdx_gps", vehicle[:position_source]
    assert_in_delta 25.062913, vehicle[:lat]
    assert_in_delta 121.564208, vehicle[:lng]
  end

  test "skips when simulation time is far from now" do
    vehicles = Transit::BusLivePositionQuery.new(
      at: @now - 10.minutes,
      route_ids: [ "taipei_307" ],
      routes: [ @route ],
      route_index: { "15183" => "taipei_307" },
      blob_fetcher: ->(_feed, _file) { blob_payload }
    ).call

    assert_empty vehicles
  end

  test "skips off-duty and zero route buses" do
    payload = {
      "BusInfo" => [
        {
          "BusID" => "OFF-01", "RouteID" => "15183", "DutyStatus" => "2",
          "Latitude" => "25.0", "Longitude" => "121.5", "GoBack" => "0"
        },
        {
          "BusID" => "ZERO-1", "RouteID" => "0", "DutyStatus" => "1",
          "Latitude" => "25.0", "Longitude" => "121.5", "GoBack" => "0"
        }
      ]
    }.to_json

    vehicles = Transit::BusLivePositionQuery.new(
      at: @now,
      route_ids: [ "taipei_307" ],
      routes: [ @route ],
      route_index: { "15183" => "taipei_307", "0" => "taipei_307" },
      blob_fetcher: ->(_feed, _file) { payload }
    ).call

    assert_empty vehicles
  end

  test "attaches GPS to campus / detour siblings of the fleet-index route" do
    campus = @route.merge("id" => "taipei_307_1652fe7623")
    base = @route

    vehicles = Transit::BusLivePositionQuery.new(
      at: @now,
      route_ids: [ campus["id"] ],
      routes: [ base, campus ],
      route_index: { "15183" => "taipei_307" },
      blob_fetcher: ->(_feed, _file) { blob_payload }
    ).call

    assert_equal 1, vehicles.size
    assert_equal campus["id"], vehicles.first[:route_id]
    assert_equal "bus:taipei_307_1652fe7623:409-FY", vehicles.first[:id]
  end

  test "uses Kaohsiung ibus GraphQL when TDX is not configured" do
    route = {
      "id" => "kaohsiung_88",
      "city_id" => "Kaohsiung",
      "name" => "88",
      "ref" => "88",
      "color" => "#e11d48"
    }
    ibus = Object.new
    ibus.define_singleton_method(:positions_for_names) do |_names|
      {
        rows: [
          {
            plate: "123-V8",
            lat: 22.627,
            lng: 120.301,
            direction: "outbound",
            route_name: "88",
            tdx_route_id: "ibus:88"
          }
        ],
        stale: false
      }
    end

    tdx_off = Object.new
    tdx_off.define_singleton_method(:configured?) { false }

    vehicles = Transit::BusLivePositionQuery.new(
      at: @now,
      route_ids: [ "kaohsiung_88" ],
      routes: [ route ],
      client: tdx_off,
      ibus_client: ibus
    ).call

    assert_equal 1, vehicles.size
    assert_equal "kaohsiung_88", vehicles.first[:route_id]
    assert_in_delta 22.627, vehicles.first[:lat]
  end

  private

  def blob_payload
    {
      "BusInfo" => [
        {
          "BusID" => "409-FY",
          "RouteID" => "15183",
          "DutyStatus" => "1",
          "BusStatus" => "0",
          "GoBack" => "0",
          "Latitude" => "25.062913",
          "Longitude" => "121.564208",
          "Speed" => "19",
          "Azimuth" => "078"
        }
      ]
    }.to_json
  end
end
