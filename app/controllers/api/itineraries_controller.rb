# frozen_string_literal: true

module Api
  class ItinerariesController < ApplicationController
    def create
      graph = Transit::Itinerary::Graph.current
      origin, destination = resolve_places(graph)
      if origin.nil? || destination.nil?
        render json: { error: "place_not_found", itineraries: [] }, status: :unprocessable_entity
        return
      end

      return create_trip(graph, origin, destination) if via_params.any?

      # Schools resolve to a campus gate (大門 / 側門), facing the other end.
      origin, destination = Transit::Itinerary::SchoolGate.snap_pair(origin, destination)

      depart_at = Time.zone.parse(params[:depart_at].to_s) || Time.current
      allow_taxi = ActiveModel::Type::Boolean.new.cast(params[:allow_taxi]) || false
      router = Transit::Itinerary::Router.new(graph, origin:, destination:, depart_at:, modes: params[:modes],
                                                   allow_taxi:,
                                                   fast: ActiveModel::Type::Boolean.new.cast(params[:fast]) || false)
      itineraries = router.call
      Transit::Itinerary::FareQuery.call(itineraries)
      Transit::Itinerary::FareBreakdown.attach_totals(itineraries)
      corridor = Transit::Itinerary::Corridor.call(itineraries)
      render json: {
        itineraries:, corridor:, notice: router.notice,
        places: { origin: origin.slice("name", "lat", "lon", "gate", "campus"), destination: destination.slice("name", "lat", "lon", "gate", "campus") }
      }
    end

    # Three or more places: origin, via stops (with a stay time each), destination.
    def create_trip(graph, origin, destination)
      via = via_params.first(Transit::Itinerary::TripPlanner::MAX_VIAS).map do |raw|
        place = Transit::Itinerary::PlaceResolver.call(raw.slice(:lat, :lon, :query, :name, :place_id, :types), graph:)
        [ place, Transit::Itinerary::TripPlanner.clamp_stay(raw[:stay_minutes]) ]
      end
      missing = via.index { |place, _| place.nil? }
      if missing
        render json: { error: "place_not_found", via_index: missing, itineraries: [] }, status: :unprocessable_entity
        return
      end

      stops = [ Transit::Itinerary::TripPlanner::Stop.new(place: origin, stay_minutes: 0) ]
      via.each { |place, stay| stops << Transit::Itinerary::TripPlanner::Stop.new(place:, stay_minutes: stay) }
      stops << Transit::Itinerary::TripPlanner::Stop.new(place: destination, stay_minutes: 0)

      depart_at = Time.zone.parse(params[:depart_at].to_s) || Time.current
      allow_taxi = ActiveModel::Type::Boolean.new.cast(params[:allow_taxi]) || false
      trip = Transit::Itinerary::TripPlanner.new(graph, stops:, depart_at:, modes: params[:modes], allow_taxi:).call
      first = trip["legs"].first || {}
      render json: {
        trip:,
        itineraries: first["itineraries"] || [],
        corridor: first["corridor"],
        notice: first["notice"]
      }
    end

    def places
      places = Transit::Itinerary::PlaceResolver.search(
        params[:q], graph: Transit::Itinerary::Graph.current, scope: params[:scope]
      )
      render json: { places: }
    end

    private

    # Both ends resolve over the network when typed by hand: do them together.
    def resolve_places(graph)
      destination_future = Thread.new do
        Rails.application.executor.wrap { Transit::Itinerary::PlaceResolver.call(place_param(:destination), graph:) }
      end
      origin = Transit::Itinerary::PlaceResolver.call(place_param(:origin), graph:)
      [ origin, destination_future.value ]
    end

    def via_params
      @via_params ||= begin
        raw = params[:via]
        list = raw.respond_to?(:map) && !raw.is_a?(String) ? raw : []
        list.filter_map do |item|
          next unless item.respond_to?(:permit)

          item.permit(:lat, :lon, :query, :name, :place_id, :stay_minutes, types: []).to_h.symbolize_keys
        end.reject { |item| item[:lat].blank? && item[:query].to_s.strip.empty? }
      end
    end

    def place_param(key)
      raw = params[key]
      return { query: raw.to_s } if raw.is_a?(String)
      return {} unless raw.respond_to?(:permit)

      raw.permit(:lat, :lon, :query, :name, :place_id, types: []).to_h.symbolize_keys
    end
  end
end
