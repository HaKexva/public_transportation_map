# frozen_string_literal: true

module Views
  module Fares
    # Left panel of the 票價查詢 page: the map pages' title bar plus the page-mode
    # tabs, so the fare page keeps the same frame as 規劃路線／查詢線路.
    class Sidebar < Views::Base
      PAGE_MODES = %w[plan lookup fare].freeze

      def initialize(active: "fare")
        @active = active
        super()
      end

      def view_template
        aside(class: "fare-sidebar flex min-w-0 shrink-0 flex-col", aria: { label: t("app.name") }) do
          div(class: "fare-sidebar__header") do
            div(class: "flex min-w-0 items-center gap-2") do
              span(class: "map-ui-panel__logo", aria: { hidden: true }) { render_map_icon }
              a(href: root_path, class: "truncate text-[15px] font-semibold leading-tight tracking-tight") { t("map.title") }
            end
            div(class: "flex shrink-0 items-center gap-1") do
              render_locale_toggle
              render_theme_toggle
            end
          end

          nav(class: "fare-sidebar__nav", aria: { label: t("map.page_modes.aria") }) do
            PAGE_MODES.each do |mode|
              active = mode == @active
              a(
                href: page_mode_href(mode),
                class: [ "fare-sidebar__link", active ? "fare-sidebar__link--active" : nil ].compact.join(" "),
                aria: { current: (active ? "page" : nil) }.compact
              ) { t("map.page_modes.#{mode}") }
            end
          end
        end
      end

      private

      def page_mode_href(mode)
        case mode
        when "plan" then plan_map_path
        when "fare" then fare_path
        else root_path
        end
      end
    end
  end
end
