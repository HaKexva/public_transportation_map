# frozen_string_literal: true

module Api
  # Plans origin → destination and returns the fare for every passenger type,
  # with and without an electronic ticket (transfer discounts need one).
  class FaresController < ApplicationController
    LEG_KEYS = %w[kind mode name line_name route_id board_at alight_at minutes fare].freeze

    def create
      graph = Transit::Itinerary::Graph.current
      origin = Transit::Itinerary::PlaceResolver.call(place_param(:origin), graph:)
      destination = Transit::Itinerary::PlaceResolver.call(place_param(:destination), graph:)
      if origin.nil? || destination.nil?
        render json: { error: "place_not_found", itineraries: [] }, status: :unprocessable_entity
        return
      end

      # Schools resolve to a campus gate (大門 / 側門), facing the other end.
      origin, destination = Transit::Itinerary::SchoolGate.snap_pair(origin, destination)

      depart_at = Time.zone.parse(params[:depart_at].to_s) || Time.current
      router = Transit::Itinerary::Router.new(graph, origin:, destination:, depart_at:, modes: params[:modes])
      itineraries = router.call
      Transit::Itinerary::FareQuery.call(itineraries)
      Transit::Itinerary::FareBreakdown.call(itineraries)

      render json: {
        origin: origin.slice("name", "lat", "lon"),
        destination: destination.slice("name", "lat", "lon"),
        itineraries: itineraries.map { |itinerary| slim(itinerary) },
        notice: router.notice
      }
    end

    private

    def slim(itinerary)
      itinerary.slice("depart_at", "arrive_at", "duration_minutes", "transfers", "fare_breakdown").merge(
        "legs" => Array(itinerary["legs"]).map do |leg|
          leg.slice(*LEG_KEYS).merge("from" => leg.dig("from", "name"), "to" => leg.dig("to", "name"))
        end
      )
    end

    def place_param(key)
      raw = params[key]
      return { query: raw.to_s } if raw.is_a?(String)
      return {} unless raw.respond_to?(:permit)

      raw.permit(:lat, :lon, :query, :name, :place_id, types: []).to_h.symbolize_keys
    end
  end
end
