# frozen_string_literal: true

require "test_helper"

class TransitItineraryCurvyRoadTest < ActiveSupport::TestCase
  test "straight road and a city grid are not flagged" do
    straight = (0..300).map { |i| [ 25.0 + i * 0.0003, 121.5 ] }
    grid = (0..16).flat_map { |i| [ [ 25.0 + i * 0.005, 121.5 + i * 0.005 ], [ 25.0 + (i + 1) * 0.005, 121.5 + i * 0.005 ] ] }

    assert_empty Transit::Itinerary::CurvyRoad.stretches(straight)
    assert_empty Transit::Itinerary::CurvyRoad.stretches(grid)
  end

  test "a switchback mountain road is flagged with its km range" do
    straight = (0..60).map { |i| [ 25.0 + i * 0.0003, 121.5 ] }
    lat = straight.last[0]
    winding = (0..400).map do |i|
      [ lat + i * 0.00012, 121.5 + 0.0006 * Math.sin(i / 3.0) ]
    end
    road = straight + winding + (1..60).map { |i| [ winding.last[0] + i * 0.0003, 121.5 ] }

    stretches = Transit::Itinerary::CurvyRoad.stretches(road)

    assert_equal 1, stretches.length
    stretch = stretches.first
    assert_operator stretch["km"], :>=, 1.5
    assert_operator stretch["from_km"], :>=, 1.0
    assert stretch["geometry"].length >= 2
  end
end
