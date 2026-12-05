# frozen_string_literal: true

module Api
  # Ferry / domestic-flight operator and timetable details from local catalogs.
  class WaterAirRouteDetailsController < ApplicationController
    def index
      render json: Transit::WaterAirRouteDetailsQuery.new(route_id: params[:route_id]).call
    end
  end
end
