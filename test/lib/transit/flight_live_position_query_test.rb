# frozen_string_literal: true

require "test_helper"

class Transit::FlightLivePositionQueryTest < ActiveSupport::TestCase
  setup do
    @now = ActiveSupport::TimeZone["Taipei"].now
    Rails.cache.clear
  end

  test "matches FR24 aircraft to catalog city-pair routes" do
    feed = -> {
      Transit::Flightradar24Feed::Result.new(
        aircraft: [
          {
            id: "abc123",
            flight: "B7-8635",
            callsign: "UIA8635",
            origin: "TSA",
            destination: "MZG",
            lat: 24.5,
            lng: 120.8,
            altitude_ft: 18000,
            speed_kt: 280,
            azimuth: 210.0,
            on_ground: false
          }
        ],
        stale: false
      )
    }

    vehicles = Transit::FlightLivePositionQuery.new(
      at: @now,
      route_ids: %w[uni_tsa_mzg mandarin_tsa_mzg],
      feed: feed
    ).call

    assert_equal 1, vehicles.size
    vehicle = vehicles.first
    assert_equal "flight:uni_tsa_mzg:abc123", vehicle[:id]
    assert_equal "uni_tsa_mzg", vehicle[:route_id]
    assert_equal "flight", vehicle[:system_id]
    assert_equal "B7-8635", vehicle[:train_number]
    assert_equal "flightradar24", vehicle[:position_source]
    assert_equal "forward", vehicle[:direction]
    assert_in_delta 24.5, vehicle[:lat]
    assert_in_delta 120.8, vehicle[:lng]
  end

  test "skips when simulation time is far from now" do
    feed = -> {
      Transit::Flightradar24Feed::Result.new(
        aircraft: [
          {
            id: "abc123",
            flight: "B7-8635",
            origin: "TSA",
            destination: "MZG",
            lat: 24.5,
            lng: 120.8,
            azimuth: 210.0,
            on_ground: false
          }
        ],
        stale: false
      )
    }

    vehicles = Transit::FlightLivePositionQuery.new(
      at: @now - 10.minutes,
      route_ids: [ "uni_tsa_mzg" ],
      feed: feed
    ).call

    assert_empty vehicles
  end

  test "ignores aircraft for routes not in the request" do
    feed = -> {
      Transit::Flightradar24Feed::Result.new(
        aircraft: [
          {
            id: "abc123",
            flight: "B7-8635",
            origin: "TSA",
            destination: "MZG",
            lat: 24.5,
            lng: 120.8,
            azimuth: 210.0,
            on_ground: false
          }
        ],
        stale: false
      )
    }

    vehicles = Transit::FlightLivePositionQuery.new(
      at: @now,
      route_ids: [ "uni_tsa_knh" ],
      feed: feed
    ).call

    assert_empty vehicles
  end
end
