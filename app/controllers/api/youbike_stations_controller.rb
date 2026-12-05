# frozen_string_literal: true

module Api
  # Public bike stations inside the current map view, with live counts.
  # Merges YouBike (operator feed) and Moovo (TDX ServiceType=3).
  # GET /api/youbike_stations?bbox=min_lat,min_lng,max_lat,max_lng&areas=00,14
  # GET /api/youbike_stations?bbox=...&regions=taipei,yunlin
  class YoubikeStationsController < ApplicationController
    LIMIT = 600
    SEARCH_LIMIT = 20

    def index
      query = params[:q].to_s.strip
      bbox = parse_bbox(params[:bbox])
      if query.empty? && bbox.nil?
        return render json: { error: "bad_bbox", stations: [] }, status: :unprocessable_entity
      end

      region_ids = resolve_region_ids
      area_codes = resolve_area_codes(region_ids)
      youbike = Transit::YoubikeFeed.call
      moovo = Transit::MoovoFeed.call
      combined = Array(youbike.stations) + Array(moovo.stations)

      if query.present?
        stations, truncated = search_stations(combined, query, area_codes: area_codes, region_ids: region_ids)
      else
        stations, truncated = Transit::YoubikeFeed.within(
          combined,
          bbox,
          limit: LIMIT,
          area_codes: area_codes,
          region_ids: region_ids
        )
      end
      payload = {
        fetched_at: [ youbike.fetched_at, moovo.fetched_at ].compact.max&.iso8601,
        total: combined.length,
        truncated: truncated,
        areas: area_codes,
        regions: region_ids,
        stations: stations.map { |station| serialize(station) }
      }
      payload[:query] = query if query.present?
      payload[:stale] = true if youbike.stale? || (moovo.stale? && moovo.stations.any?)
      if youbike.stations.empty? && youbike.error.present? && moovo.stations.empty?
        payload[:error] = "youbike_unavailable"
      end
      render json: payload
    end

    # Find stations by name / district / address across all feeds (no bbox).
    def search_stations(stations, query, area_codes: nil, region_ids: nil)
      needle = query.downcase
      codes = Array(area_codes).map(&:to_s).presence
      regions = Array(region_ids).map(&:to_s).presence

      matched = stations.select do |station|
        if regions
          next false unless regions.include?(station[:region_id].to_s)
        elsif codes
          next false unless codes.include?(station[:area_code].to_s)
        end

        haystack = [ station[:name], station[:name_en], station[:district], station[:address], station[:id] ]
          .map { |value| value.to_s.downcase }
          .join(" ")
        haystack.include?(needle)
      end

      ranked = matched.sort_by do |station|
        name = station[:name].to_s.downcase
        name_en = station[:name_en].to_s.downcase
        score = if name == needle then 0
          elsif name.start_with?(needle) then 1
          elsif name_en.start_with?(needle) then 2
          else 3
        end
        [ score, station[:name].to_s ]
      end
      [ ranked.first(SEARCH_LIMIT), ranked.length > SEARCH_LIMIT ]
    end

    private

    def resolve_region_ids
      params[:regions].to_s.split(",").map(&:strip).reject(&:blank?).presence
    end

    def resolve_area_codes(region_ids)
      from_areas = params[:areas].to_s.split(",").map(&:strip).reject(&:blank?)
      from_regions = Transit::BikeShareCatalog.area_codes_for(region_ids || [])
      codes = (from_areas + from_regions).uniq
      # Region ids alone (e.g. Moovo) should not force an empty YouBike area filter.
      return nil if region_ids.present? && from_areas.empty?

      codes.presence
    end

    def parse_bbox(raw)
      parts = raw.to_s.split(",").map { |part| Float(part, exception: false) }
      return nil unless parts.length == 4 && parts.all?

      min_lat, min_lng, max_lat, max_lng = parts
      return nil unless min_lat.between?(-90, 90) && max_lat.between?(-90, 90)
      return nil unless min_lng.between?(-180, 180) && max_lng.between?(-180, 180)

      [ [ min_lat, max_lat ].min, [ min_lng, max_lng ].min, [ min_lat, max_lat ].max, [ min_lng, max_lng ].max ]
    end

    def serialize(station)
      station.slice(
        :id, :name, :name_en, :district, :address, :area_code, :region_id,
        :brand, :system, :system_en, :legacy, :dockless, :lat, :lng, :open, :capacity,
        :bikes, :docks, :bikes_by_type, :updated_at
      )
    end
  end
end
