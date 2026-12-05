# frozen_string_literal: true

module Api
  # Congestion layer. `shapes` / `live` are the freeways; `roads` is every
  # other road, loaded per map box. `shapes` is static (cached by the browser for
  # an hour); `live` is one small record per section, refreshed every minute.
  class TrafficController < ApplicationController
    def shapes
      expires_in 1.hour, public: true
      render json: {
        sections: Transit::FreewayTraffic.sections.map { |section|
          section.slice("id", "name", "road", "direction", "limit", "coords")
        }
      }
    end

    # 快速道路 / 省道 / 縣道 / city streets in the map's box, with live levels:
    # GET /api/traffic/roads?bbox=south,west,north,east&zoom=12
    def roads
      bbox = params[:bbox].to_s.split(",").map { |value| Float(value, exception: false) }
      if bbox.length != 4 || bbox.any?(&:nil?)
        render json: { error: "bad_bbox" }, status: :unprocessable_entity
        return
      end

      south, west, north, east = bbox
      bbox = [ [ south, north ].min, [ west, east ].min, [ south, north ].max, [ west, east ].max ]
      expires_in 45.seconds, public: true
      render json: Transit::RoadTraffic.snapshot(bbox, params[:zoom].to_i).merge(
        "imported" => Transit::RoadTraffic.available?,
        "live" => Transit::RoadTraffic.live_available?,
        "source" => "交通部 TDX 即時路況"
      )
    end

    def live
      expires_in 30.seconds, public: true
      render json: Transit::FreewayTraffic.live.merge(
        "source" => "國道高速公路局 TDCS",
        "scope" => "freeway"
      )
    end
  end
end
