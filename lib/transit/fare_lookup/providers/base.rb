# frozen_string_literal: true

module Transit
  module FareLookup
    module Providers
      class Base
        # Dropdown keys, in order. The last two are always origin / destination.
        def steps
          raise NotImplementedError
        end

        def choices(_step, _params)
          []
        end

        def quote(_params)
          nil
        end

        private

        def english?
          I18n.locale.to_s == "en"
        end

        def localized(zh, en)
          english? && en.present? ? en : zh
        end

        # `search` is extra text the dropdown's search box matches (other
        # spellings, station codes); the label and value always match.
        def choice(value, label, search: nil, default: false)
          { "value" => value.to_s, "label" => label.to_s, "search" => search.presence, "default" => (default || nil) }.compact
        end

        def t(key, **options)
          I18n.t("fare_lookup.#{key}", **options)
        end

        # { passenger, min, max } — min == max for a flat fare.
        def row(passenger, min, max = min)
          { "passenger" => passenger, "min" => min, "max" => max }
        end

        def group(rows, title: nil, note: nil)
          { "title" => title, "note" => note, "rows" => rows }.compact
        end

        def result(origin:, destination:, groups: [], notes: [], **extra)
          { "origin" => origin, "destination" => destination, "groups" => groups, "notes" => notes }.merge(extra.stringify_keys)
        end

        def unavailable(origin:, destination:, reason:, **extra)
          result(origin:, destination:, unavailable: reason, **extra)
        end

        # [zh, en, ref] triples as the routes manifest lists a line's stations.
        def manifest_stations(route)
          Array(route["station_names"]).each_slice(3).filter_map do |zh, en, ref|
            { "name" => zh.to_s, "name_en" => en.to_s, "ref" => ref.to_s } if zh.present?
          end
        end
      end
    end
  end
end
