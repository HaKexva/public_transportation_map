# frozen_string_literal: true

class FaresController < ApplicationController
  # 票價查詢 hub: one card per transport mode, plus the route-planner lookup.
  def index
    @modes = Transit::FareLookup::MODES
  end

  # Fare of a planned door-to-door trip (the original 票價查詢 page).
  def plan
    @passenger_types = Transit::Itinerary::FareBreakdown.passenger_types
    @depart_default = Time.zone.now.change(sec: 0)
  end

  # Pick stops from dropdowns for one transport mode.
  def mode
    @mode = params[:mode].to_s
    @steps = Transit::FareLookup.steps(@mode)
    raise ActionController::RoutingError, "Unknown fare mode: #{@mode}" if @steps.empty?
  end
end
