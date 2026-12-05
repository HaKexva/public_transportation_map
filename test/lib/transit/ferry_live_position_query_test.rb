# frozen_string_literal: true

require "test_helper"

class Transit::FerryLivePositionQueryTest < ActiveSupport::TestCase
  setup do
    @now = ActiveSupport::TimeZone["Taipei"].now
    Rails.cache.clear
  end

  test "matches AIS passenger boats to ferry city-pair routes" do
    feed = -> {
      Transit::MarineTrafficFeed::Result.new(
        vessels: [
          {
            id: "416005445",
            name: "CHI FU NO1",
            mmsi: "416005445",
            ship_type: 60,
            lat: 22.619663,
            lng: 120.269875,
            speed_kt: 0.0,
            azimuth: 180.0,
            provider: "mot_ais"
          }
        ],
        stale: false,
        provider: "mot_ais"
      )
    }

    vehicles = Transit::FerryLivePositionQuery.new(
      at: @now,
      route_ids: %w[cijin_ferry liuqiu_ferry],
      feed: feed
    ).call

    assert_equal 1, vehicles.size
    vehicle = vehicles.first
    assert_equal "ferry:cijin_ferry:416005445", vehicle[:id]
    assert_equal "cijin_ferry", vehicle[:route_id]
    assert_equal "ferry", vehicle[:system_id]
    assert_equal "CHI FU NO1", vehicle[:train_number]
    assert_equal "mot_ais", vehicle[:position_source]
    assert_in_delta 22.619663, vehicle[:lat]
    assert_in_delta 120.269875, vehicle[:lng]
  end

  test "skips when simulation time is far from now" do
    feed = -> {
      Transit::MarineTrafficFeed::Result.new(
        vessels: [
          {
            id: "416005445",
            name: "CHI FU NO1",
            mmsi: "416005445",
            ship_type: 60,
            lat: 22.619663,
            lng: 120.269875,
            speed_kt: 0.0,
            provider: "mot_ais"
          }
        ],
        stale: false,
        provider: "mot_ais"
      )
    }

    vehicles = Transit::FerryLivePositionQuery.new(
      at: @now - 10.minutes,
      route_ids: [ "cijin_ferry" ],
      feed: feed
    ).call

    assert_empty vehicles
  end

  test "ignores vessels for routes not in the request" do
    feed = -> {
      Transit::MarineTrafficFeed::Result.new(
        vessels: [
          {
            id: "416005445",
            name: "CHI FU NO1",
            mmsi: "416005445",
            ship_type: 60,
            lat: 22.619663,
            lng: 120.269875,
            speed_kt: 0.0,
            provider: "mot_ais"
          }
        ],
        stale: false,
        provider: "mot_ais"
      )
    }

    vehicles = Transit::FerryLivePositionQuery.new(
      at: @now,
      route_ids: [ "liuqiu_ferry" ],
      feed: feed
    ).call

    assert_empty vehicles
  end
end
