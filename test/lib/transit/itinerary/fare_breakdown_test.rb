# frozen_string_literal: true

require "test_helper"

class Transit::ItineraryFareBreakdownTest < ActiveSupport::TestCase
  CITIES = { "bus:tp1" => "Taipei", "bus:tp2" => "NewTaipei", "bus:kh" => "Kaohsiung" }.freeze

  def breakdown
    Transit::Itinerary::FareBreakdown.new(city_for: ->(route_id) { CITIES[route_id] })
  end

  def section_fare(adult:, student: nil, student_card: nil, child: nil, senior: nil, zones: 0)
    prices = [
      { "fare_class" => "adult", "payment" => "cash", "price" => adult },
      { "fare_class" => "adult", "payment" => "card", "price" => adult }
    ]
    if student
      prices << { "fare_class" => "student", "payment" => "cash", "price" => student }
      prices << { "fare_class" => "student", "payment" => "card", "price" => student_card || student }
    end
    prices << { "fare_class" => "child", "payment" => "cash", "price" => child } if child
    prices << { "fare_class" => "child", "payment" => "card", "price" => child } if child
    prices << { "fare_class" => "senior", "payment" => "cash", "price" => senior } if senior
    prices << { "fare_class" => "senior", "payment" => "card", "price" => senior } if senior
    {
      "kind" => "section", "adult" => adult, "adult_max" => adult * (zones + 1),
      "max_sections" => zones + 1, "prices" => prices
    }
  end

  def bus(route_id, fare, board:, alight:)
    {
      "kind" => "ride", "mode" => "bus", "name" => "公車", "route_id" => route_id,
      "board_at" => board, "alight_at" => alight, "fare" => fare
    }
  end

  def metro(system, board:, alight:)
    {
      "kind" => "ride", "mode" => "metro", "name" => "捷運", "route_id" => "#{system}:BL:0",
      "board_at" => board, "alight_at" => alight
    }
  end

  def walk
    { "kind" => "walk", "mode" => "walk", "fare" => { "kind" => "free", "adult" => 0 } }
  end

  test "prices each passenger type from the leg's own class prices" do
    itinerary = { "legs" => [ walk, bus("bus:tp1", section_fare(adult: 15, student: 15, student_card: 12, child: 8, senior: 7),
                                          board: "2026-12-03T08:00:00+08:00", alight: "2026-12-03T08:20:00+08:00") ] }

    result = breakdown.for(itinerary)

    assert_equal({ "min" => 15, "max" => 15, "exact" => true }, result["adult"]["cash"]["total"])
    assert_equal 15, result["student"]["cash"]["total"]["min"]
    assert_equal 12, result["student"]["card"]["total"]["min"]
    assert_equal 8, result["child"]["cash"]["total"]["min"]
    assert_equal 7, result["senior"]["cash"]["total"]["min"]
  end

  test "a class the route has no price for gives no total" do
    itinerary = { "legs" => [ bus("bus:tp1", section_fare(adult: 15), board: "2026-12-03T08:00:00+08:00", alight: "2026-12-03T08:20:00+08:00") ] }

    result = breakdown.for(itinerary)

    assert_nil result["student"]["cash"]["total"]
    assert_equal false, result["student"]["cash"]["complete"]
    assert_equal "class_unavailable", result["student"]["cash"]["missing"].first["reason"]
    assert_equal 15, result["adult"]["cash"]["total"]["min"]
  end

  test "student cash falls back to adult when only card student fare is listed" do
    fare = {
      "kind" => "section", "adult" => 15, "adult_max" => 15, "max_sections" => 1,
      "prices" => [
        { "fare_class" => "adult", "payment" => "cash", "price" => 15 },
        { "fare_class" => "adult", "payment" => "card", "price" => 15 },
        { "fare_class" => "student", "payment" => "card", "price" => 12 }
      ]
    }
    itinerary = { "legs" => [ bus("bus:tp1", fare, board: "2026-12-03T08:00:00+08:00", alight: "2026-12-03T08:20:00+08:00") ] }

    result = breakdown.for(itinerary)

    assert_equal 12, result["student"]["card"]["total"]["min"]
    assert_equal 15, result["student"]["cash"]["total"]["min"]
  end

  test "stage and od ranges only price adults" do
    fare = { "kind" => "range", "adult_min" => 20, "adult_max" => 60 }
    itinerary = { "legs" => [ bus("bus:tp1", fare, board: "2026-12-03T08:00:00+08:00", alight: "2026-12-03T08:20:00+08:00") ] }

    result = breakdown.for(itinerary)

    assert_equal({ "min" => 20, "max" => 60, "exact" => false }, result["adult"]["cash"]["total"])
    assert_nil result["child"]["cash"]["total"]
  end

  test "bus to bus inside 北北基 within an hour takes the transfer discount off the second ride" do
    itinerary = { "legs" => [
      bus("bus:tp1", section_fare(adult: 15), board: "2026-12-03T08:00:00+08:00", alight: "2026-12-03T08:20:00+08:00"),
      walk,
      bus("bus:tp2", section_fare(adult: 15), board: "2026-12-03T08:30:00+08:00", alight: "2026-12-03T08:50:00+08:00")
    ] }

    result = breakdown.for(itinerary)

    card = result["adult"]["card"]
    assert_equal 1, card["transfers"].size
    assert_equal({ "min" => 22, "max" => 22, "exact" => true }, card["total"])
    assert_equal({ "min" => 30, "max" => 30 }, card["subtotal"])
    assert_equal({ "min" => 8, "max" => 8 }, card["discount"])
    # Paying cash / no electronic ticket: no discount.
    assert_empty result["adult"]["cash"]["transfers"]
    assert_equal 30, result["adult"]["cash"]["total"]["min"]
  end

  test "the discount never exceeds the second ride's fare" do
    itinerary = { "legs" => [
      bus("bus:tp1", section_fare(adult: 15, senior: 7), board: "2026-12-03T08:00:00+08:00", alight: "2026-12-03T08:20:00+08:00"),
      bus("bus:tp2", section_fare(adult: 15, senior: 7), board: "2026-12-03T08:25:00+08:00", alight: "2026-12-03T08:50:00+08:00")
    ] }

    senior = breakdown.for(itinerary)["senior"]["card"]

    assert_equal 7, senior["transfers"].first["amount_max"]
    assert_equal 7, senior["total"]["min"]
  end

  test "no discount when the transfer takes longer than an hour or leaves 北北基" do
    late = { "legs" => [
      bus("bus:tp1", section_fare(adult: 15), board: "2026-12-03T08:00:00+08:00", alight: "2026-12-03T08:20:00+08:00"),
      bus("bus:tp2", section_fare(adult: 15), board: "2026-12-03T09:30:00+08:00", alight: "2026-12-03T09:50:00+08:00")
    ] }
    away = { "legs" => [
      bus("bus:tp1", section_fare(adult: 15), board: "2026-12-03T08:00:00+08:00", alight: "2026-12-03T08:20:00+08:00"),
      bus("bus:kh", section_fare(adult: 15), board: "2026-12-03T08:30:00+08:00", alight: "2026-12-03T08:50:00+08:00")
    ] }

    assert_empty breakdown.for(late)["adult"]["card"]["transfers"]
    assert_empty breakdown.for(away)["adult"]["card"]["transfers"]
  end

  test "metro to bus discounts the bus ride; the metro fare stays unknown" do
    itinerary = { "legs" => [
      metro("taipei_metro", board: "2026-12-03T08:00:00+08:00", alight: "2026-12-03T08:20:00+08:00"),
      bus("bus:tp1", section_fare(adult: 15), board: "2026-12-03T08:30:00+08:00", alight: "2026-12-03T08:50:00+08:00")
    ] }

    card = breakdown.for(itinerary)["adult"]["card"]

    assert_equal 7, card["legs"].last["max"] - card["transfers"].first["amount_max"]
    assert_equal false, card["transfers"].first["pending"]
    assert_nil card["total"]
    assert_equal "no_data", card["missing"].first["reason"]
  end

  test "bus to metro discount is pending because the metro fare is unknown" do
    itinerary = { "legs" => [
      bus("bus:tp1", section_fare(adult: 15), board: "2026-12-03T08:00:00+08:00", alight: "2026-12-03T08:20:00+08:00"),
      metro("taipei_metro", board: "2026-12-03T08:30:00+08:00", alight: "2026-12-03T08:50:00+08:00")
    ] }

    transfer = breakdown.for(itinerary)["adult"]["card"]["transfers"].first

    assert_equal true, transfer["pending"]
    assert_equal 8, transfer["amount_max"]
  end

  test "call attaches fare_breakdown to every itinerary" do
    itineraries = [ { "legs" => [ walk ] } ]

    Transit::Itinerary::FareBreakdown.call(itineraries, city_for: ->(_id) { nil })

    assert_equal({ "min" => 0, "max" => 0 }, itineraries.first["fare_breakdown"]["adult"]["cash"]["subtotal"])
  end

  test "totals give each passenger's card total, nil for an unpriced type" do
    itinerary = { "legs" => [ bus("bus:tp1", section_fare(adult: 15, child: 8, senior: 7),
                                   board: "2026-12-03T08:00:00+08:00", alight: "2026-12-03T08:20:00+08:00") ] }

    totals = breakdown.totals(itinerary)

    assert_equal({ "min" => 15, "max" => 15, "exact" => true, "discounted" => false }, totals["adult"])
    assert_equal 8, totals["child"]["min"]
    assert_equal 7, totals["senior"]["min"]
    assert_nil totals["student"]
    assert_equal %w[adult student child senior disabled], totals.keys
  end

  test "totals flag the transfer discount in the card price" do
    itinerary = { "legs" => [
      bus("bus:tp1", section_fare(adult: 15), board: "2026-12-03T08:00:00+08:00", alight: "2026-12-03T08:20:00+08:00"),
      bus("bus:tp2", section_fare(adult: 15), board: "2026-12-03T08:30:00+08:00", alight: "2026-12-03T08:50:00+08:00")
    ] }

    adult = breakdown.totals(itinerary)["adult"]

    assert_equal 22, adult["min"]
    assert adult["discounted"]
  end

  test "totals are nil when no passenger type can be priced" do
    itinerary = { "legs" => [ metro("taipei_metro", board: "2026-12-03T08:00:00+08:00", alight: "2026-12-03T08:20:00+08:00") ] }

    assert_nil breakdown.totals(itinerary)
    assert_nil Transit::Itinerary::FareBreakdown.attach_totals([ itinerary ]).first["fare_totals"]
  end
end
