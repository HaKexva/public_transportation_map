# frozen_string_literal: true

module Api
  # Dropdown choices and the fare for one transport mode of the 票價查詢 page.
  # Selections arrive as one param per step (system, city, route, origin …).
  class FareLookupController < ApplicationController
    before_action :set_provider

    def choices
      step = params[:step].to_s
      return render(json: { error: "unknown_step" }, status: :unprocessable_entity) unless @provider.steps.include?(step)

      render json: { choices: @provider.choices(step, selections) }
    end

    def quote
      result = @provider.quote(selections)
      return render(json: { error: "not_found" }, status: :not_found) unless result

      render json: result
    end

    private

    def set_provider
      @provider = Transit::FareLookup.provider(params[:mode]) if Transit::FareLookup::MODES.include?(params[:mode].to_s)
      render(json: { error: "unknown_mode" }, status: :unprocessable_entity) unless @provider
    end

    def selections
      params.permit(*@provider.steps).to_h
    end
  end
end
