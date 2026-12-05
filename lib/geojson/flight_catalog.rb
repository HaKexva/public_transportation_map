# frozen_string_literal: true

require "fileutils"
require "json"

module Geojson
  # Domestic island flights for the map layer sidebar. Each line is the standard
  # track learned from real flights (FlightTrackLibrary); routes nobody has been
  # observed flying yet fall back to a great-circle sketch between the airports.
  module FlightCatalog
    Line = Struct.new(
      :slug, :name, :name_en, :ref, :color, :branch_of, :output_subdir, :airline,
      keyword_init: true
    )

    ARC_SAMPLES = 48

    module_function

    def lines
      Transit::FlightScheduleCatalog.routes.map do |slug, entry|
        Line.new(
          slug: slug,
          name: entry[:name],
          name_en: entry[:name_en],
          ref: route_ref(entry),
          color: route_color(entry),
          branch_of: nil,
          output_subdir: "flight",
          airline: entry[:airline]
        )
      end
    end

    # Operator code + airport pair, e.g. "AE TSA–MZG" (華信), "B7 TSA–MZG" (立榮).
    def route_ref(entry)
      "#{airline_code(entry)} #{entry[:from].to_s.upcase}–#{entry[:to].to_s.upcase}"
    end

    def airline_code(entry)
      Transit::FlightScheduleCatalog.airline(entry[:airline])&.fetch(:code, nil) || "--"
    end

    def route_color(entry)
      Transit::FlightScheduleCatalog.airline(entry[:airline])&.fetch(:color, nil) ||
        Transit::FlightScheduleCatalog::COLOR
    end

    def write_all!(root: Rails.root.join("public/geojson/flight"), tracks_root: Geojson::FlightTrackLibrary::ROOT)
      FileUtils.mkdir_p(root)
      Transit::FlightScheduleCatalog.routes.each do |slug, entry|
        write_route!(slug, entry, root: root, tracks_root: tracks_root)
      end
      lines.length
    end

    def write_route!(slug, entry, root: Rails.root.join("public/geojson/flight"), tracks_root: Geojson::FlightTrackLibrary::ROOT)
      from = Transit::FlightScheduleCatalog.airport(entry[:from])
      to = Transit::FlightScheduleCatalog.airport(entry[:to])
      raise "missing airport for #{slug}" if from.nil? || to.nil?

      color = route_color(entry)
      ref = route_ref(entry)
      observed = Geojson::FlightTrackLibrary.track_for(slug, root: tracks_root)
      coordinates = observed || great_circle(
        from[:lon].to_f, from[:lat].to_f,
        to[:lon].to_f, to[:lat].to_f
      )
      payload = {
        "type" => "FeatureCollection",
        "name" => "飛機#{entry[:name]}",
        "properties" => {
          "source" => entry[:source],
          "network" => "飛機",
          "ref" => ref
        },
        "features" => [
          {
            "type" => "Feature",
            "properties" => {
              "feature_type" => "route",
              "ref" => ref,
              "name" => entry[:name],
              "name_en" => entry[:name_en],
              "color" => color,
              "track_source" => observed ? "observed" : "great_circle"
            },
            "geometry" => { "type" => "LineString", "coordinates" => coordinates }
          },
          airport_feature(from, entry[:from], entry[:name], color, "01"),
          airport_feature(to, entry[:to], entry[:name], color, "02")
        ]
      }
      File.write(root.join("#{slug}.geojson"), JSON.pretty_generate(payload))
    end

    def airport_feature(airport, code, line_name, color, _suffix = nil)
      airport_code = code.to_s.upcase
      {
        "type" => "Feature",
        "properties" => {
          "feature_type" => "airport",
          "ref" => airport_code,
          "airport_code" => airport_code,
          "name" => airport[:name],
          "name_en" => airport[:name_en],
          "line" => line_name,
          "color" => color
        },
        "geometry" => {
          "type" => "Point",
          "coordinates" => [ airport[:lon].to_f, airport[:lat].to_f ]
        }
      }
    end

    def great_circle(lon1, lat1, lon2, lat2, samples: ARC_SAMPLES)
      phi1 = lat1 * Math::PI / 180.0
      lam1 = lon1 * Math::PI / 180.0
      phi2 = lat2 * Math::PI / 180.0
      lam2 = lon2 * Math::PI / 180.0
      delta = 2 * Math.asin(Math.sqrt(
        Math.sin((phi2 - phi1) / 2)**2 +
          Math.cos(phi1) * Math.cos(phi2) * Math.sin((lam2 - lam1) / 2)**2
      ))
      return [ [ lon1, lat1 ], [ lon2, lat2 ] ] if delta < 1e-9

      (0..samples).map do |i|
        fraction = i / samples.to_f
        a = Math.sin((1 - fraction) * delta) / Math.sin(delta)
        b = Math.sin(fraction * delta) / Math.sin(delta)
        x = a * Math.cos(phi1) * Math.cos(lam1) + b * Math.cos(phi2) * Math.cos(lam2)
        y = a * Math.cos(phi1) * Math.sin(lam1) + b * Math.cos(phi2) * Math.sin(lam2)
        z = a * Math.sin(phi1) + b * Math.sin(phi2)
        lat = Math.atan2(z, Math.sqrt(x * x + y * y)) * 180.0 / Math::PI
        lon = Math.atan2(y, x) * 180.0 / Math::PI
        [ lon.round(6), lat.round(6) ]
      end
    end
  end
end
