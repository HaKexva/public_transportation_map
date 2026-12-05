# frozen_string_literal: true

require "test_helper"

class Transit::ItineraryTaxiFareTest < ActiveSupport::TestCase
  Fare = Transit::Itinerary::TaxiFare

  test "the flag fall covers the first 1.25 km" do
    assert_equal 85, Fare.estimate(meters: 800, depart_at: "2026-10-26T14:00")["adult_min"]
    assert_equal 85, Fare.estimate(meters: 1250, depart_at: "2026-10-26T14:00")["adult_min"]
  end

  test "adds 5 NTD for each started 200 m after that" do
    assert_equal 90, Fare.estimate(meters: 1251, depart_at: "2026-10-26T14:00")["adult_min"]
    assert_equal 85 + (5 * 50), Fare.estimate(meters: 1250 + 10_000, depart_at: "2026-10-26T14:00")["adult_min"]
  end

  test "adds the night surcharge between 23:00 and 06:00" do
    assert_equal 105, Fare.estimate(meters: 1000, depart_at: "2026-10-26T23:30")["adult_min"]
    assert_equal 105, Fare.estimate(meters: 1000, depart_at: "2026-10-26T05:59")["adult_min"]
    assert_equal 85, Fare.estimate(meters: 1000, depart_at: "2026-10-26T06:00")["adult_min"]
  end

  test "returns a fixed meter price with no traffic pad" do
    fare = Fare.estimate(meters: 10_000, depart_at: "2026-10-26T14:00")

    assert fare["taxi"]
    assert_equal "range", fare["kind"]
    assert_equal 85 + (5 * 44), fare["adult_min"]
    assert_equal fare["adult_min"], fare["adult_max"]
  end

  test "no distance, no estimate" do
    assert_nil Fare.estimate(meters: 0)
  end

  test "a shuttle leg gets the estimate and counts in the itinerary total" do
    leg = {
      "kind" => "walk", "mode" => "walk", "shuttle" => true, "name" => "接駁",
      "board_at" => "2026-10-26T14:00:00+08:00", "path_meters" => 6_250.0,
      "from" => { "lat" => 25.0, "lon" => 121.5 }, "to" => { "lat" => 25.05, "lon" => 121.5 }
    }
    itinerary = { "legs" => [ leg ] }

    Transit::Itinerary::FareQuery.call([ itinerary ], details_query: ->(_id) { flunk "no bus lookup" })

    assert_equal true, leg["fare"]["taxi"]
    assert_equal 85 + (5 * 25), leg["fare"]["adult_min"]
    assert_equal leg["fare"]["adult_min"], itinerary["fare_total"]["adult_min"]
    assert_equal leg["fare"]["adult_max"], itinerary["fare_total"]["adult_max"]
  end

  test "the per-passenger breakdown prices a shuttle leg too" do
    leg = {
      "kind" => "walk", "mode" => "walk", "shuttle" => true, "name" => "接駁",
      "fare" => Fare.estimate(meters: 5_000, depart_at: "2026-10-26T14:00")
    }
    totals = Transit::Itinerary::FareBreakdown.new(city_for: ->(_id) { nil }).totals({ "legs" => [ leg ] })

    assert_equal leg["fare"]["adult_min"], totals.dig("adult", "min")
  end
end
