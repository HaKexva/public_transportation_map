# frozen_string_literal: true

require "test_helper"

class TransitItineraryTraTrackTest < ActiveSupport::TestCase
  TAIPEI = { "lat" => 25.0478, "lon" => 121.5171 }.freeze
  YILAN = { "lat" => 24.7566, "lon" => 121.7580 }.freeze
  HUALIEN = { "lat" => 23.9927, "lon" => 121.6013 }.freeze

  test "follows the stitched rails across lines instead of a chord" do
    path = Transit::Itinerary::TraTrack.path([ TAIPEI, YILAN ])

    assert path.length > 100
    chord = Transit::Itinerary::Geometry.meters(TAIPEI["lat"], TAIPEI["lon"], YILAN["lat"], YILAN["lon"])
    length = path.each_cons(2).sum { |a, b| Transit::Itinerary::Geometry.meters(a[0], a[1], b[0], b[1]) }
    assert_operator length, :>=, chord
    assert_operator length, :<=, chord * 3
  end

  test "joins through intermediate stops and thins long rides" do
    path = Transit::Itinerary::TraTrack.path([ TAIPEI, YILAN, HUALIEN ])

    assert path.length > 100
    assert_operator path.length, :<=, Transit::Itinerary::TraTrack::MAX_POINTS
  end

  test "gives up when a stop is far from any track" do
    assert_nil Transit::Itinerary::TraTrack.path([ TAIPEI, { "lat" => 23.47, "lon" => 120.96 } ])
  end
end
