# frozen_string_literal: true

require "test_helper"

class Transit::Itinerary::BikeRouteTest < ActiveSupport::TestCase
  # Roughly 1 km apart along latitude 25.0 (0.009 deg ≈ 1 km).
  def station(id, lat, lng, bikes: 5, docks: 5, open: true)
    { id:, name: "站#{id}", lat:, lng:, bikes:, docks:, open:, updated_at: nil }
  end

  def point(lat, lng)
    { "name" => "p", "lat" => lat, "lon" => lng }
  end

  test "plans walk, ride, walk through stations with bikes and docks" do
    stations = [
      station("a", 25.000, 121.500),
      station("b", 25.009, 121.500)
    ]

    plan = Transit::Itinerary::BikeRoute.plan(
      origin: point(25.0002, 121.5001),
      destination: point(25.0092, 121.5001),
      stations:
    )

    assert plan
    assert_equal "a", plan[:start][:id]
    assert_equal "b", plan[:finish][:id]
    assert plan[:ride_minutes].positive?
  end

  test "pickup needs a bike and drop-off needs an empty dock" do
    stations = [
      station("empty_pickup", 25.000, 121.500, bikes: 0),
      station("full_drop", 25.009, 121.500, docks: 0),
      station("good_drop", 25.0095, 121.500, docks: 3)
    ]

    plan = Transit::Itinerary::BikeRoute.plan(
      origin: point(25.0, 121.5),
      destination: point(25.0096, 121.5),
      stations:
    )

    assert_nil plan
  end

  test "closed stations are skipped" do
    stations = [
      station("a", 25.000, 121.500, open: false),
      station("b", 25.009, 121.500)
    ]

    assert_nil Transit::Itinerary::BikeRoute.plan(
      origin: point(25.0, 121.5),
      destination: point(25.009, 121.5),
      stations:
    )
  end

  test "trips too short to be worth biking return nil" do
    stations = [
      station("a", 25.000, 121.500),
      station("b", 25.002, 121.500)
    ]

    assert_nil Transit::Itinerary::BikeRoute.plan(
      origin: point(25.0, 121.5),
      destination: point(25.002, 121.5),
      stations:
    )
  end

  test "stations farther than the access radius are ignored" do
    stations = [
      station("a", 25.000, 121.500),
      station("b", 25.009, 121.500)
    ]

    assert_nil Transit::Itinerary::BikeRoute.plan(
      origin: point(25.05, 121.5),
      destination: point(25.009, 121.5),
      stations:
    )
  end
end
