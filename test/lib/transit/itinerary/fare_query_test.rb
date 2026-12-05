# frozen_string_literal: true

require "test_helper"

class Transit::ItineraryFareQueryTest < ActiveSupport::TestCase
  def query_with(fares_by_route)
    details_query = ->(route_id) do
      fare = fares_by_route[route_id]
      fare ? { fare: } : { error: "not_found" }
    end
    Transit::Itinerary::FareQuery.new(details_query:)
  end

  def walk_leg
    { "kind" => "walk", "mode" => "walk", "name" => "步行" }
  end

  def bus_leg(route_id)
    { "kind" => "ride", "mode" => "bus", "name" => "公車", "route_id" => route_id }
  end

  def metro_leg
    { "kind" => "ride", "mode" => "metro", "name" => "捷運", "route_id" => "metro:1" }
  end

  test "walking is free and totals to zero" do
    itinerary = { "legs" => [ walk_leg ] }

    Transit::Itinerary::FareQuery.call([ itinerary ], details_query: ->(_id) { flunk "no bus lookup" })

    assert_equal({ "kind" => "free", "adult" => 0 }, itinerary["legs"].first["fare"])
    assert_equal({ "adult_min" => 0, "adult_max" => 0, "exact" => true }, itinerary["fare_total"])
  end

  test "section bus fare becomes a per-leg range and a total range" do
    itinerary = { "legs" => [ walk_leg, bus_leg("bus:1") ] }
    query = query_with(
      "bus:1" => {
        pricing: "section",
        prices: [ { fare_class: "adult", price: 15 }, { fare_class: "senior", price: 8 } ],
        buffer_zones: [ { direction: 0, from: "甲", to: "乙" } ]
      }
    )

    query.attach!(itinerary)

    fare = itinerary["legs"].last["fare"]
    assert_equal "section", fare["kind"]
    assert_equal 15, fare["adult"]
    assert_equal 30, fare["adult_max"]
    assert_equal({ "adult_min" => 15, "adult_max" => 30, "exact" => false }, itinerary["fare_total"])
  end

  test "od bus fare uses the stored adult range" do
    itinerary = { "legs" => [ bus_leg("bus:od") ] }

    query_with("bus:od" => { pricing: "od", adult_range: [ 15, 42 ] }).attach!(itinerary)

    assert_equal({ "kind" => "range", "adult_min" => 15, "adult_max" => 42 }, itinerary["legs"].first["fare"])
    assert_equal({ "adult_min" => 15, "adult_max" => 42, "exact" => false }, itinerary["fare_total"])
  end

  test "free bus totals to zero" do
    itinerary = { "legs" => [ bus_leg("bus:free") ] }

    query_with("bus:free" => { free: true }).attach!(itinerary)

    assert_equal 0, itinerary["fare_total"]["adult_max"]
    assert itinerary["fare_total"]["exact"]
  end

  test "modes without fare data get no fare and no total" do
    itinerary = { "legs" => [ metro_leg ] }

    Transit::Itinerary::FareQuery.call([ itinerary ], details_query: ->(_id) { flunk "no bus lookup" })

    assert_nil itinerary["legs"].first["fare"]
    assert_nil itinerary["fare_total"]
  end

  test "a bus leg without stored fare data keeps total unknown but walk still shows free" do
    itinerary = { "legs" => [ walk_leg, bus_leg("bus:missing") ] }

    query_with({}).attach!(itinerary)

    assert_equal({ "kind" => "free", "adult" => 0 }, itinerary["legs"].first["fare"])
    assert_nil itinerary["legs"].last["fare"]
    assert_nil itinerary["fare_total"]
  end

  test "totals sum across two bus legs" do
    itinerary = { "legs" => [ bus_leg("bus:a"), bus_leg("bus:b") ] }
    query = query_with(
      "bus:a" => { pricing: "od", adult_range: [ 15, 15 ] },
      "bus:b" => { pricing: "od", adult_range: [ 20, 20 ] }
    )

    query.attach!(itinerary)

    assert_equal({ "adult_min" => 35, "adult_max" => 35, "exact" => true }, itinerary["fare_total"])
  end
end
