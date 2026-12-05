# frozen_string_literal: true

module Transit
  module Itinerary
    # Per-passenger-type fare for planned itineraries (after FareQuery has put
    # a `fare` on each leg), including transfer discounts.
    #
    # For every passenger type × payment (electronic card / cash) it returns
    # leg fares, the discounts applied and a total range. A total is only
    # given when every paid leg has a price for that passenger type; a
    # discount on a leg whose own fare is unknown (e.g. metro) is listed as
    # `pending` and never subtracted from a guessed number.
    class FareBreakdown
      RULES_PATH = Rails.root.join("config/fare_rules.yml")

      class << self
        def rules
          @rules ||= YAML.safe_load_file(RULES_PATH, aliases: false).deep_stringify_keys
        end

        attr_writer :rules

        def passenger_types
          rules.fetch("passenger_types")
        end

        def call(itineraries, city_for: nil)
          breakdown = new(city_for:)
          Array(itineraries).each { |itinerary| itinerary["fare_breakdown"] = breakdown.for(itinerary) }
          itineraries
        end

        # Compact per-passenger totals for the planner results. Adds
        # `fare_totals` only when at least one passenger type has a total, and
        # never lets a fare problem break route planning.
        def attach_totals(itineraries, city_for: nil)
          breakdown = new(city_for:)
          Array(itineraries).each do |itinerary|
            totals = breakdown.totals(itinerary)
            itinerary["fare_totals"] = totals if totals
          rescue StandardError => e
            Rails.logger.warn("[FareBreakdown] totals skipped: #{e.class}: #{e.message}")
          end
          itineraries
        end
      end

      def initialize(city_for: nil)
        @city_for = city_for || ->(route_id) { RouteCatalog.find(route_id.to_s)&.dig("city_id") }
        @rules = self.class.rules.fetch("transfer_discounts", [])
      end

      def for(itinerary)
        legs = Array(itinerary["legs"])
        self.class.passenger_types.index_with do |passenger|
          { "card" => variant(legs, passenger, card: true), "cash" => variant(legs, passenger, card: false) }
        end
      end

      # { passenger => { "min","max","exact","discounted" } | nil } using the
      # electronic-card price (transfer discounts included); nil when that
      # passenger type has no complete total. Returns nil if nobody has one.
      def totals(itinerary)
        by_passenger = self.for(itinerary).transform_values do |variants|
          card = variants.dig("card", "total")
          next unless card

          cash = variants.dig("cash", "total")
          card.merge("discounted" => discounted?(card, cash))
        end
        by_passenger if by_passenger.values.any?
      end

      private

      def discounted?(card, cash)
        return false unless cash

        card["min"] < cash["min"] || card["max"] < cash["max"]
      end

      def variant(legs, passenger, card:)
        amounts = legs.map { |leg| leg_amount(leg, passenger, card:) }
        transfers = card ? transfers_for(legs, amounts) : []
        apply_transfers!(amounts, transfers)

        rides = legs.each_index.select { |index| paid_leg?(legs[index]) }
        missing = rides.select { |index| amounts[index].nil? }
        subtotal = sum(rides.filter_map { |index| amounts[index] && amounts[index][:gross] })
        discount = sum(transfers.reject { |t| t["pending"] }.map { |t| [ t["amount_min"], t["amount_max"] ] })

        {
          "legs" => rides.map { |index| leg_row(index, legs[index], amounts[index]) },
          "transfers" => transfers,
          "subtotal" => subtotal,
          "discount" => discount,
          "total" => missing.empty? && rides.any? ? total(rides, amounts) : nil,
          "complete" => missing.empty?,
          "missing" => missing.map { |index| missing_row(index, legs[index], passenger) }
        }
      end

      # A leg that needs a ticket (walking and fare-free rides do not).
      def paid_leg?(leg)
        leg["kind"] == "ride" || taxi_leg?(leg)
      end

      # A shuttle / taxi hop carries an estimated metered fare (same for every
      # passenger type, so it is never discounted).
      def taxi_leg?(leg)
        leg["shuttle"] && leg.dig("fare", "taxi")
      end

      def leg_amount(leg, passenger, card:)
        fare = leg["fare"]
        if taxi_leg?(leg)
          range = [ fare["adult_min"].to_i, fare["adult_max"].to_i ]
          return { gross: range, net: range.dup }
        end
        return { gross: [ 0, 0 ], net: [ 0, 0 ] } if leg["kind"] == "walk"
        return nil unless fare.is_a?(Hash)

        gross = case fare["kind"]
        when "free" then [ 0, 0 ]
        when "section"
          price = section_unit_price(fare, passenger, card:)
          price && [ price, price * [ fare["max_sections"].to_i, 1 ].max ]
        when "range"
          passenger == "adult" ? [ fare["adult_min"].to_i, fare["adult_max"].to_i ] : nil
        end
        gross && { gross: gross, net: gross.dup }
      end

      # Prefer the matching TicketType (card=3 / cash=1). Untagged legacy rows
      # apply to both. When student card exists but cash does not, 投幣同全票.
      def section_unit_price(fare, passenger, card:)
        prices = Array(fare["prices"])
        payment = card ? "card" : "cash"
        entry = prices.find { |row| row["fare_class"] == passenger && row["payment"] == payment }
        entry ||= prices.find { |row| row["fare_class"] == passenger && row["payment"].blank? }
        if entry.nil? && passenger == "student" && !card && student_card_price?(prices)
          entry = prices.find { |row| row["fare_class"] == "adult" && row["payment"] == "cash" } ||
            prices.find { |row| row["fare_class"] == "adult" && row["payment"].blank? } ||
            prices.find { |row| row["fare_class"] == "adult" }
        end
        entry&.dig("price")
      end

      def student_card_price?(prices)
        prices.any? { |row| row["fare_class"] == "student" && row["payment"] == "card" }
      end

      def transfers_for(legs, amounts)
        rides = legs.each_index.select { |index| paid_leg?(legs[index]) }
        result = []
        rides.each_cons(2) do |from_index, to_index|
          rule = @rules.find { |candidate| applies?(candidate, legs[from_index], legs[to_index]) }
          next unless rule

          result << transfer_row(rule, from_index, to_index, amounts[to_index])
        end
        result
      end

      def applies?(rule, from_leg, to_leg)
        return false unless rule["pairs"].any? { |pair| pair == [ category(from_leg), category(to_leg) ] }
        return false unless in_scope?(rule, from_leg) && in_scope?(rule, to_leg)
        return false if free_leg?(from_leg) || free_leg?(to_leg)

        gap = minutes_between(from_leg["alight_at"], to_leg["board_at"])
        gap && gap >= 0 && gap <= rule["window_minutes"].to_i
      end

      def category(leg)
        leg["mode"].to_s
      end

      def in_scope?(rule, leg)
        case category(leg)
        when "bus" then Array(rule["bus_city_ids"]).include?(@city_for.call(leg["route_id"]))
        when "metro" then Array(rule["metro_system_ids"]).include?(leg["route_id"].to_s.split(":").first)
        else false
        end
      end

      def free_leg?(leg)
        leg.dig("fare", "kind") == "free"
      end

      def minutes_between(from_iso, to_iso)
        return nil if from_iso.blank? || to_iso.blank?

        ((Time.zone.parse(to_iso) - Time.zone.parse(from_iso)) / 60).round
      rescue ArgumentError
        nil
      end

      def transfer_row(rule, from_index, to_index, to_amount)
        amount = rule["amount"].to_i
        row = {
          "rule_id" => rule["id"],
          "from_leg" => from_index,
          "to_leg" => to_index
        }
        if to_amount
          min = [ amount, to_amount[:gross][0] ].min
          max = [ amount, to_amount[:gross][1] ].min
          row.merge("amount_min" => min, "amount_max" => max, "pending" => false)
        else
          # The later ride has no price here (e.g. metro): the discount is
          # real but cannot be applied to a known number.
          row.merge("amount_min" => 0, "amount_max" => amount, "pending" => true)
        end
      end

      def apply_transfers!(amounts, transfers)
        transfers.reject { |t| t["pending"] }.each do |transfer|
          net = amounts[transfer["to_leg"]][:net]
          net[0] -= transfer["amount_min"]
          net[1] -= transfer["amount_max"]
        end
      end

      def total(rides, amounts)
        range = sum(rides.map { |index| amounts[index][:net] })
        range.merge("exact" => range["min"] == range["max"])
      end

      def sum(ranges)
        { "min" => ranges.sum { |range| range[0] }, "max" => ranges.sum { |range| range[1] } }
      end

      def leg_row(index, leg, amount)
        row = { "leg" => index, "mode" => leg["mode"], "name" => leg["name"], "route_id" => leg["route_id"] }
        return row.merge("available" => false) unless amount

        row.merge(
          "available" => true,
          "min" => amount[:gross][0],
          "max" => amount[:gross][1]
        )
      end

      def missing_row(index, leg, passenger)
        fare = leg["fare"]
        reason = if fare.nil? then "no_data" else "class_unavailable" end
        { "leg" => index, "name" => leg["name"], "mode" => leg["mode"], "reason" => reason, "passenger" => passenger }
      end
    end
  end
end
