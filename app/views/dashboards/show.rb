# frozen_string_literal: true

module Views
  module Dashboards
    class Show < Views::Base
      def initialize(routes_manifest: {}, page_mode: "lookup", transport_mode: "rail")
        @routes_manifest = routes_manifest
        @page_mode = page_mode.to_s.presence_in(%w[lookup plan]) || "lookup"
        @transport_mode = if @page_mode == "plan"
          "rail"
        else
          transport_mode.to_s.presence_in(%w[rail bus ferry flight bike]) || "rail"
        end
        super()
      end

      def plan_page?
        @page_mode == "plan"
      end

      METRO_SYSTEM_META = [
        { id: "taipei_metro", color: "#A74C00", badge: :amber },
        { id: "new_taipei_metro", color: "#E95A0C", badge: :orange },
        { id: "taoyuan_metro", color: "#0073B7", badge: :blue },
        { id: "taichung_metro", color: "#8FC31F", badge: :lime },
        { id: "kaohsiung_metro", color: "#FAA73F", badge: :orange }
      ].freeze

      def view_template
        div(
          class: "map-split-layout is-booting fixed inset-0 flex flex-col overflow-hidden bg-background md:flex-row",
          data: {
            controller: "map split-pane",
            map_auto_default_layers_value: "false",
            map_page_mode_value: @page_mode,
            map_transport_mode_value: @transport_mode,
            map_routes_manifest_url_value: static_geojson_url("geojson/routes.json"),
            map_metro_depots_url_value: static_geojson_url("geojson/metro_depots.json"),
            map_bus_depots_url_value: static_geojson_url("geojson/bus_depots.json"),
            map_out_of_station_transfers_url_value: static_geojson_url("geojson/out_of_station_transfers.json"),
            map_carto_api_key_value: carto_api_key,
            map_google_maps_api_key_value: google_maps_api_key,
            map_youbike_labels_value: youbike_labels.to_json,
            map_traffic_labels_value: traffic_labels.to_json,
            map_bike_share_catalog_value: bike_share_catalog.to_json,
            map_taoyuan_trunk_names_value: Geojson::BusCatalog.taoyuan_trunk_names_payload.to_json,
            map_taipei_trunk_former_value: Geojson::BusCatalog.taipei_trunk_former_payload.to_json,
            map_bus_frequency_holiday_value: bus_frequency_holiday_today?
          },
          aria: { busy: "true" }
        ) do
          div(
            class: "map-layers-backdrop",
            data: { action: "click->map#closeMobileLayers" },
            aria: { hidden: true }
          )

          aside(
            class: "map-split-layout__sidebar flex min-h-0 min-w-0 flex-col",
            data: { split_pane_target: "sidebar", map_target: "layersSidebar" },
            aria: { label: t("map.layers_aria") }
          ) do
            div(
              class: "map-sheet-handle",
              data: { action: "pointerdown->map#startMobileSheetDrag" },
              aria: { hidden: true }
            )
            render_layers_panel
          end

          div(
            class: "map-split-layout__resizer shrink-0",
            role: "separator",
            aria: {
              label: t("map.resizer_aria"),
              orientation: "vertical",
              valuemin: 240,
              valuemax: 720,
              valuenow: 352
            },
            tabindex: 0,
            data: {
              split_pane_target: "resizer",
              action: "pointerdown->split-pane#startDrag"
            }
          )

          div(
            class: "map-split-layout__map relative min-h-0 min-w-0 flex-1",
            data: { split_pane_target: "mapPane" }
          ) do
            div(
              id: "taiwan-region-map",
              class: "absolute inset-0 z-0 h-full w-full",
              data: { map_target: "map" },
              role: "region",
              aria: { label: t("map.map_aria") }
            )
            render_mobile_map_toolbar
            div(class: "map-top-controls") do
              render_page_mode_switcher
              render_transport_mode_switcher if !plan_page?
            end
            # The time panel drives live vehicle simulation, which only the
            # route lookup pages use; planning has its own departure time.
            render_time_scrubber unless plan_page?
            render_dashboard_route_inspector
          end

          render_legend_dialog
          render_problem_report_dialog
          render_share_dialog
        end
      end

      private

      def category_chips
        [
          { id: "metro", label: t("map.categories.metro") },
          { id: "tra", label: t("map.categories.tra") },
          { id: "hsr", label: t("map.categories.hsr") },
          { id: "sugar_railway", label: t("map.categories.sugar_railway") },
          { id: "other", label: t("map.categories.other") }
        ]
      end

      def metro_layer
        {
          id: "all_metro",
          label: t("map.layers.metro.label"),
          color: "#A74C00",
          badge: :amber,
          description: t("map.layers.metro.description")
        }
      end

      def tra_system
        {
          id: "tra",
          label: t("map.layers.tra.label"),
          color: "#004B87",
          badge: :blue,
          description: t("map.layers.tra.description")
        }
      end

      def hsr_system
        {
          id: "hsr",
          label: t("map.layers.hsr.label"),
          color: "#DB5325",
          badge: :orange,
          description: t("map.layers.hsr.description")
        }
      end

      def ferry_system
        {
          id: "ferry",
          label: t("map.layers.ferry.label"),
          color: "#0891b2",
          badge: :cyan,
          description: t("map.layers.ferry.description")
        }
      end

      def flight_system
        {
          id: "flight",
          label: t("map.layers.flight.label"),
          color: "#7c3aed",
          badge: :secondary,
          description: t("map.layers.flight.description")
        }
      end

      def bus_system
        {
          id: "bus",
          label: t("map.layers.bus.label"),
          color: "#2563eb",
          badge: :blue,
          description: t("map.layers.bus.description")
        }
      end

      def other_system
        {
          id: "other",
          label: t("map.layers.other.label"),
          color: "#64748B",
          badge: :secondary,
          description: t("map.layers.other.description")
        }
      end

      def sugar_system
        {
          id: "sugar_railway",
          label: t("map.layers.sugar_railway.label"),
          color: "#B45309",
          badge: :orange,
          description: t("map.layers.sugar_railway.description")
        }
      end

      def metro_systems
        METRO_SYSTEM_META.map do |meta|
          meta.merge(
            label: t("map.metro_systems.#{meta[:id]}.label"),
            description: t("map.metro_systems.#{meta[:id]}.description")
          )
        end
      end

      def legend_route_lines
        # Only the two-tone parallel is worth a legend row: the same-colour
        # parallels (Danhai branches, airport skytrain) look like a single
        # thicker line here and are already stated in the sidebar — the
        # Danhai group thumb draws them side by side, and the skytrain /
        # Danhai rows carry their own "並排" notes.
        [
          {
            label: t("map.legend_routes.airport_mrt.label"),
            note: t("map.legend_routes.airport_mrt.note"),
            style: :parallel,
            colors: [ "#0073B7", "#6A2C91" ]
          }
        ]
      end

      def legend_transfer_lines
        [
          { label: t("map.legend_transfers.passage.label"), note: t("map.legend_transfers.passage.note"), color: "#404040", style: :solid },
          { label: t("map.legend_transfers.fare_discount.label"), note: t("map.legend_transfers.fare_discount.note"), color: "#737373", style: :dashed },
          { label: t("map.legend_transfers.walk_transfer.label"), note: t("map.legend_transfers.walk_transfer.note"), color: "#a3a3af", style: :dotted }
        ]
      end

      def legend_markers
        [
          { label: t("map.legend_markers.station"), type: :station, color: "#666666" },
          { label: t("map.legend_markers.terminal"), type: :terminal, color: "#A74C00" },
          { label: t("map.legend_markers.transfer.label"), type: :transfer, colors: [ "#E3002C", "#A74C00" ], note: t("map.legend_markers.transfer.note") },
          {
            label: t("map.legend_markers.airport_mrt_transfer.label"),
            type: :airport_mrt_transfer,
            colors: [ "#0073B7", "#6A2C91" ],
            note: t("map.legend_markers.airport_mrt_transfer.note")
          },
          { label: t("map.legend_markers.depot"), type: :depot, color: "#64748B" },
          { label: t("map.legend_markers.out_of_station.label"), type: :out_of_station, color: "#737373", note: t("map.legend_markers.out_of_station.note") },
          { label: t("map.legend_markers.angle_station"), type: :angle_station, color: "#00AFE2" }
        ]
      end

      def legend_bus_lines
        [
          {
            label: t("map.legend_bus.direction.label"),
            note: t("map.legend_bus.direction.note"),
            style: :arrow,
            color: "#2563eb"
          },
          {
            label: t("map.legend_bus.joint.label"),
            note: t("map.legend_bus.joint.note"),
            style: :joint,
            colors: [ "#F97316", "#7CB342" ]
          }
        ]
      end

      def legend_bus_markers
        [
          { label: t("map.legend_bus.stop.label"), type: :bus_stop, color: "#2563eb", note: t("map.legend_bus.stop.note") },
          { label: t("map.legend_bus.selected.label"), type: :bus_stop_selected, note: t("map.legend_bus.selected.note") },
          { label: t("map.legend_markers.bus_dispatch"), type: :bus_dispatch, color: "#2563eb" }
        ]
      end

      def legend_ferry_lines
        [
          {
            label: t("map.legend_ferry.route.label"),
            note: t("map.legend_ferry.route.note"),
            color: "#0891b2",
            style: :solid
          }
        ]
      end

      def legend_ferry_markers
        [
          { label: t("map.legend_ferry.pier.label"), type: :station, color: "#0891b2", note: t("map.legend_ferry.pier.note") },
          { label: t("map.legend_ferry.vessel.label"), type: :dot, color: "#0e7490", note: t("map.legend_ferry.vessel.note") }
        ]
      end

      def legend_flight_lines
        [
          {
            label: t("map.legend_flight.route.label"),
            note: t("map.legend_flight.route.note"),
            color: "#7c3aed",
            style: :dashed
          }
        ]
      end

      def legend_flight_markers
        [
          { label: t("map.legend_flight.airport.label"), type: :airport, color: "#7c3aed", note: t("map.legend_flight.airport.note") },
          { label: t("map.legend_flight.aircraft.label"), type: :dot, color: "#6d28d9", note: t("map.legend_flight.aircraft.note") }
        ]
      end

      def legend_bike_markers
        [
          { label: t("map.legend_bike.available.label"), type: :bike_scale, note: t("map.legend_bike.available.note") },
          { label: t("map.legend_bike.no_bikes.label"), type: :dot, color: "#f59e0b", note: t("map.legend_bike.no_bikes.note") },
          { label: t("map.legend_bike.no_docks.label"), type: :dot, color: "#ef4444", note: t("map.legend_bike.no_docks.note") },
          { label: t("map.legend_bike.closed.label"), type: :dot, color: "#94a3b8", note: t("map.legend_bike.closed.note") }
        ]
      end

      def legend_description_for_mode
        return t("map.legend_description_plan") if plan_page?

        case @transport_mode
        when "bus" then t("map.legend_description_bus")
        when "ferry" then t("map.legend_description_ferry")
        when "flight" then t("map.legend_description_flight")
        when "bike" then t("map.legend_description_bike")
        else t("map.legend_description")
        end
      end

      def render_legend_dialog
        render RubyUI::Dialog.new(class: "contents") do
          render RubyUI::DialogTrigger.new(class: "hidden", id: "map-legend-dialog-root") do
            button(type: "button", class: "hidden") { t("map.legend") }
          end

          render RubyUI::DialogContent.new(size: :sm, id: "map-legend") do
            render RubyUI::DialogHeader.new do
              render RubyUI::DialogTitle.new { t("map.legend") }
              render RubyUI::DialogDescription.new { legend_description_for_mode }
            end

            div(class: "map-legend-dialog__body space-y-3") do
              render_legend_body_for_mode
              p(class: "text-xs text-muted-foreground") { t(google_maps_api_key.present? ? "map.basemap_legend_google" : "map.basemap_legend") }
            end
          end
        end
      end

      def render_legend_body_for_mode
        if plan_page?
          render_legend_section(t("map.legend_sections.special_routes"), legend_route_lines) { |item| render_legend_line_item(item) }
          render_legend_section(t("map.legend_sections.ferry_routes"), legend_ferry_lines) { |item| render_legend_line_item(item) }
          render_legend_section(t("map.legend_sections.flight_routes"), legend_flight_lines) { |item| render_legend_line_item(item) }
          return
        end

        case @transport_mode
        when "bus"
          render_legend_frequency
          render_legend_section(t("map.legend_sections.bus_routes"), legend_bus_lines) { |item| render_legend_line_item(item) }
          render_legend_section(t("map.legend_sections.bus_stops"), legend_bus_markers) { |item| render_legend_marker_item(item) }
        when "ferry"
          render_legend_section(t("map.legend_sections.ferry_routes"), legend_ferry_lines) { |item| render_legend_line_item(item) }
          render_legend_section(t("map.legend_sections.ferry_markers"), legend_ferry_markers) { |item| render_legend_marker_item(item) }
        when "flight"
          render_legend_section(t("map.legend_sections.flight_routes"), legend_flight_lines) { |item| render_legend_line_item(item) }
          render_legend_section(t("map.legend_sections.flight_markers"), legend_flight_markers) { |item| render_legend_marker_item(item) }
        when "bike"
          render_legend_section(t("map.legend_sections.bike_stations"), legend_bike_markers) { |item| render_legend_marker_item(item) }
        else
          render_legend_section(t("map.legend_sections.special_routes"), legend_route_lines) { |item| render_legend_line_item(item) }
          render_legend_section(t("map.legend_sections.transfers"), legend_transfer_lines) { |item| render_legend_line_item(item) }
          render_legend_section(t("map.legend_sections.stations"), legend_markers) { |item| render_legend_marker_item(item) }
        end
      end

      def render_basemap_select
        div(class: "map-basemap-select min-w-0") do
          label(for: "map-basemap-select", class: "sr-only") { t("map.basemap_label") }
          select(
            id: "map-basemap-select",
            class: "map-basemap-select__control h-8 w-full min-w-0 rounded-md border border-border bg-background px-2 text-xs font-medium text-foreground shadow-xs",
            aria: { label: t("map.basemap_label") },
            data: {
              map_target: "basemapSelect",
              action: "change->map#setBasemapStyle"
            }
          ) do
            if google_maps_api_key.present?
              option(value: "google") { t("map.google_basemap") }
            end
            option(value: "nlsc", selected: true) { t("map.nlsc_basemap") }
            option(value: "carto") { t("map.carto_basemap") }
            option(value: "sat") { t("map.satellite_basemap") }
          end
        end
      end

      def render_legend_open_button(variant: :outline, size: :sm, class_name: "w-full", id: nil)
        render RubyUI::Button.new(
          variant: variant,
          size: size,
          class: class_name,
          id: id,
          type: :button,
          data: { action: "click->map#openLegend" }
        ) { t("map.legend") }
      end

      def render_report_problem_button(variant: :outline, size: :sm, class_name: "w-full", id: nil)
        render RubyUI::Button.new(
          variant: variant,
          size: size,
          class: class_name,
          id: id,
          type: :button,
          data: { action: "click->map#openProblemReport" }
        ) { t("map.report_problem") }
      end

      def render_problem_report_dialog
        render RubyUI::Dialog.new(class: "contents") do
          render RubyUI::DialogTrigger.new(class: "hidden", id: "map-problem-report-dialog-root") do
            button(type: "button", class: "hidden") { t("map.report_problem") }
          end

          render RubyUI::DialogContent.new(size: :md, id: "map-problem-report") do
            render RubyUI::DialogHeader.new do
              render RubyUI::DialogTitle.new { t("problem_reports.dialog_title") }
              render RubyUI::DialogDescription.new { t("problem_reports.dialog_description") }
            end

            form(
              class: "space-y-3",
              data: {
                controller: "problem-report",
                action: "submit->problem-report#submit",
                problem_report_url_value: api_problem_reports_path,
                problem_report_success_value: t("problem_reports.success"),
                problem_report_error_value: t("problem_reports.error"),
                problem_report_draw_none_value: t("problem_reports.draw_none"),
                problem_report_draw_count_value: t("problem_reports.draw_count"),
                problem_report_draw_again_value: t("problem_reports.draw_button_again"),
                problem_report_draw_first_value: t("problem_reports.draw_button")
              }
            ) do
              div(class: "space-y-1.5") do
                label(class: "text-xs font-medium text-muted-foreground", for: "problem-report-category") { t("problem_reports.category_label") }
                select(
                  id: "problem-report-category",
                  name: "category",
                  class: "h-9 w-full rounded-md border border-border bg-background px-2 text-sm",
                  data: { problem_report_target: "category" }
                ) do
                  ProblemReport::CATEGORIES.each do |key|
                    option(value: key) { t("problem_reports.categories.#{key}") }
                  end
                end
              end

              div(class: "space-y-1.5") do
                label(class: "text-xs font-medium text-muted-foreground", for: "problem-report-route") { t("problem_reports.route_label") }
                input(
                  id: "problem-report-route",
                  type: "text",
                  name: "route_label",
                  autocomplete: "off",
                  placeholder: t("problem_reports.route_placeholder"),
                  class: "h-9 w-full rounded-md border border-border bg-background px-2 text-sm",
                  data: { problem_report_target: "routeLabel" }
                )
                input(type: "hidden", name: "route_id", data: { problem_report_target: "routeId" })
              end

              div(class: "space-y-1.5") do
                label(class: "text-xs font-medium text-muted-foreground", for: "problem-report-body") { t("problem_reports.body_label") }
                textarea(
                  id: "problem-report-body",
                  name: "body",
                  rows: 5,
                  required: true,
                  placeholder: t("problem_reports.body_placeholder"),
                  class: "w-full rounded-md border border-border bg-background px-2 py-2 text-sm leading-relaxed",
                  data: { problem_report_target: "body" }
                )
              end

              div(class: "space-y-1.5", data: { problem_report_draw: "true" }) do
                span(class: "block text-xs font-medium text-muted-foreground") { t("problem_reports.draw_label") }
                div(class: "flex flex-wrap items-center gap-2") do
                  button(
                    type: "button",
                    class: "inline-flex h-9 items-center gap-1.5 rounded-md border border-border bg-background px-3 text-sm hover:bg-accent",
                    data: {
                      action: "click->problem-report#startDraw",
                      problem_report_target: "drawButton"
                    }
                  ) { t("problem_reports.draw_button") }
                  button(
                    type: "button",
                    hidden: true,
                    class: "inline-flex h-9 items-center rounded-md px-2 text-sm text-muted-foreground hover:text-foreground",
                    data: {
                      action: "click->problem-report#clearDraw",
                      problem_report_target: "drawClear"
                    }
                  ) { t("problem_reports.draw_clear") }
                  span(
                    class: "text-xs text-muted-foreground",
                    data: { problem_report_target: "drawStatus" }
                  ) { t("problem_reports.draw_none") }
                end
              end

              p(
                class: "min-h-[1.25rem] text-xs",
                hidden: true,
                data: { problem_report_target: "status" }
              )

              div(class: "flex justify-end gap-2 pt-1") do
                render RubyUI::Button.new(
                  variant: :primary,
                  size: :sm,
                  type: :submit,
                  data: { problem_report_target: "submit" }
                ) { t("problem_reports.submit") }
              end
            end
          end
        end
      end

      def render_share_dialog
        render RubyUI::Dialog.new(class: "contents") do
          render RubyUI::DialogTrigger.new(class: "hidden", id: "map-share-dialog-root") do
            button(type: "button", class: "hidden") { t("js.explore.share") }
          end

          render RubyUI::DialogContent.new(size: :sm, id: "map-share") do
            render RubyUI::DialogHeader.new do
              render RubyUI::DialogTitle.new { t("js.explore.share") }
              render RubyUI::DialogDescription.new { t("js.explore.share_description") }
            end

            div(class: "space-y-3") do
              div(class: "space-y-1.5") do
                label(class: "text-xs font-medium text-muted-foreground", for: "map-share-url") { t("js.explore.share_url_label") }
                input(
                  id: "map-share-url",
                  type: "text",
                  readonly: true,
                  autocomplete: "off",
                  class: "h-9 w-full rounded-md border border-border bg-background px-2 text-sm",
                  data: { share_url: true }
                )
              end
              p(class: "min-h-[1.25rem] text-xs text-muted-foreground", data: { share_status: true }, aria: { live: "polite" })
              div(class: "flex justify-end gap-2 pt-1") do
                render RubyUI::Button.new(
                  variant: :primary,
                  size: :sm,
                  type: "button",
                  id: "map-share-copy"
                ) { t("js.explore.share_copy") }
              end
            end
          end
        end
      end

      def render_page_mode_switcher
        div(
          class: "map-page-mode",
          role: "tablist",
          aria: { label: t("map.page_modes.aria") }
        ) do
          lookup_href = if plan_page?
            root_path
          else
            case @transport_mode
            when "bus" then bus_map_path
            when "ferry" then ferry_map_path
            when "flight" then flight_map_path
            when "bike" then bike_map_path
            else root_path
            end
          end
          [
            { id: "plan", label: t("map.page_modes.plan"), href: plan_map_path },
            { id: "lookup", label: t("map.page_modes.lookup"), href: lookup_href },
            { id: "fare", label: t("map.page_modes.fare"), href: fare_path }
          ].each do |mode|
            active = mode[:id] == @page_mode

            a(
              href: mode[:href],
              class: [
                "map-page-mode__chip",
                active ? "map-page-mode__chip--active" : nil
              ].compact.join(" "),
              role: "tab",
              aria: { selected: active, pressed: active, current: (active ? "page" : nil) }.compact,
              data: {
                map_target: "pageModeChip",
                page_mode: mode[:id],
                turbo_action: "advance"
              }
            ) { mode[:label] }
          end
        end
      end

      def render_transport_mode_switcher
        div(
          class: "map-transport-mode",
          role: "tablist",
          aria: { label: t("map.transport_modes.aria") }
        ) do
          [
            { id: "rail", label: t("map.transport_modes.rail"), href: root_path },
            { id: "bus", label: t("map.transport_modes.bus"), href: bus_map_path },
            { id: "ferry", label: t("map.transport_modes.ferry"), href: ferry_map_path },
            { id: "flight", label: t("map.transport_modes.flight"), href: flight_map_path },
            { id: "bike", label: t("map.transport_modes.bike"), href: bike_map_path }
          ].each do |mode|
            active = mode[:id] == @transport_mode

            a(
              href: mode[:href],
              class: [
                "map-transport-mode__chip",
                active ? "map-transport-mode__chip--active" : nil
              ].compact.join(" "),
              role: "tab",
              aria: { selected: active, pressed: active, current: (active ? "page" : nil) }.compact,
              data: {
                map_target: "transportModeChip",
                transport_mode: mode[:id],
                action: "click->map#selectTransportMode",
                turbo_action: "advance"
              }
            ) { mode[:label] }
          end
        end
      end

      def render_dashboard_route_inspector
        aside(
          class: "route-inspector pointer-events-auto absolute bottom-4 right-4 z-[500] hidden max-h-[70vh] w-[min(22rem,calc(100%-2rem))] flex-col overflow-hidden rounded-xl border border-border bg-background/95 shadow-lg backdrop-blur-sm",
          data: { map_target: "routeStopsPanel" }
        ) do
          div(class: "route-inspector__handle shrink-0 border-b border-border/50 px-3 py-2") do
            div(class: "flex items-start justify-between gap-2") do
              div(class: "min-w-0") do
                p(class: "truncate text-[11px] leading-tight text-muted-foreground", data: { map_target: "routeStopsPath" }) { "" }
                p(class: "truncate text-sm font-medium", data: { map_target: "routeStopsTitle" }) { "" }
                p(class: "text-xs text-muted-foreground", data: { map_target: "routeStopsMeta" }) { "" }
              end
              render_cancel_route_display_button
            end
            render_route_view_switcher(views: [
              [ "map", t("route.view_modes.stops") ],
              [ "official", t("route.view_modes.route_map") ],
              [ "details", t("route.view_modes.details") ]
            ])
          end
          div(
            class: "flex min-h-0 flex-1 flex-col overflow-hidden",
            data: { map_target: "routeStopsSection" }
          ) do
            render_official_route_panel
            ol(
              class: "min-h-0 flex-1 list-none overflow-y-auto p-2",
              data: { map_target: "routeStopsList" }
            )
            p(
              class: "hidden px-3 py-6 text-center text-sm text-muted-foreground",
              data: { map_target: "routeStopsEmpty" }
            ) { t("route.no_stops") }
            div(
              class: "route-inspector__details hidden min-h-0 flex-1 overflow-y-auto p-3",
              data: { map_target: "routeDetailsPanel" }
            )
          end
        end
      end

      def render_mobile_map_toolbar
        div(class: "map-mobile-toolbar") do
          render RubyUI::Button.new(
            variant: :primary,
            size: :sm,
            type: :button,
            class: "shadow-md",
            data: { action: "click->map#openMobileLayers" }
          ) { plan_page? ? t("map.itinerary.title") : t("map.layers_button") }
          render_legend_open_button(variant: :outline, size: :sm, class_name: "shadow-md", id: "map-legend-trigger-mobile")
          render RubyUI::Button.new(
            variant: :outline,
            size: :sm,
            type: :button,
            class: "shadow-md",
            data: { action: "click->map#resetViewport" }
          ) { t("map.reset_viewport") }
        end
      end

      def render_legend_frequency
        div(class: "map-legend-section space-y-2") do
          render RubyUI::Text.new(as: "p", size: "1", weight: "muted", class: "uppercase tracking-wide") { t("map.legend_sections.frequency") }
          div(class: "flex items-center gap-3") do
            span(class: "map-legend-frequency", aria: { hidden: true }) do
              # Top = 班次少／淺／細; bottom = 班次多／實／粗.
              span(class: "map-legend-frequency__bar", style: "--frequency-ink: 18%; --frequency-weight: 2px")
              span(class: "map-legend-frequency__bar", style: "--frequency-ink: 55%; --frequency-weight: 3px")
              span(class: "map-legend-frequency__bar", style: "--frequency-ink: 100%; --frequency-weight: 5px")
            end
            div(class: "min-w-0") do
              render RubyUI::Text.new(as: "p", size: "2", class: "font-medium leading-tight") { t("map.legend_frequency.label") }
              render RubyUI::Text.new(as: "p", size: "1", weight: "muted", class: "leading-tight") { t("map.legend_frequency.note") }
            end
          end
        end
      end

      def render_legend_section(title, items, &block)
        div(class: "map-legend-section space-y-2") do
          render RubyUI::Text.new(as: "p", size: "1", weight: "muted", class: "uppercase tracking-wide") { title }
          div(class: "space-y-2.5") do
            items.each { |item| block.call(item) }
          end
        end
      end

      def render_legend_line_item(item)
        div(class: "flex items-center gap-3") do
          span(class: "map-legend-swatch", aria: { hidden: true }) do
            if item[:style] == :arrow
              span(class: "map-legend-bus-arrow", style: "--bus-arrow-color: #{item[:color]}; --bus-arrow-bearing: 90deg") do
                span(class: "bus-route-arrow")
              end
            elsif item[:style] == :parallel
              render_legend_parallel_lines(item[:colors])
            elsif item[:style] == :joint
              render_legend_joint_line(item[:colors])
            else
              span(
                class: legend_line_swatch_classes(item[:style]),
                style: "--legend-line-color: #{item[:color]}"
              )
            end
          end
          div(class: "min-w-0") do
            render RubyUI::Text.new(as: "p", size: "2", class: "font-medium leading-tight") { item[:label] }
            if item[:note]
              render RubyUI::Text.new(as: "p", size: "1", weight: "muted", class: "leading-tight") { item[:note] }
            end
          end
        end
      end

      def render_legend_parallel_lines(colors)
        div(class: "map-legend-parallel-lines", aria: { hidden: true }) do
          colors.each do |color|
            span(
              class: "map-legend-line map-legend-line--solid",
              style: "--legend-line-color: #{color}"
            )
          end
        end
      end

      def render_legend_joint_line(colors)
        primary, secondary = colors
        div(
          class: "map-legend-joint-line",
          aria: { hidden: true },
          style: "--legend-joint-a: #{primary}; --legend-joint-b: #{secondary}"
        ) do
          span(class: "map-legend-joint-line__base")
          span(class: "map-legend-joint-line__dash")
        end
      end

      def render_legend_marker_item(item)
        div(class: "flex items-center gap-3") do
          span(class: "map-legend-swatch", aria: { hidden: true }) do
            render_legend_marker_swatch(item)
          end
          div(class: "min-w-0") do
            render RubyUI::Text.new(as: "p", size: "2", class: "font-medium leading-tight") { item[:label] }
            if item[:note]
              render RubyUI::Text.new(as: "p", size: "1", weight: "muted", class: "leading-tight") { item[:note] }
            end
          end
        end
      end

      def render_legend_marker_swatch(item)
        case item[:type]
        when :station
          span(class: "map-legend-station", style: "background-color: #{item[:color]}")
        when :terminal
          div(
            class: "terminal-station-marker map-legend-terminal-marker",
            style: "--terminal-line-color: #{item[:color]}",
            aria: { hidden: true }
          )
        when :transfer
          left, right = item[:colors]
          div(class: "transfer-station-marker map-legend-transfer-marker", aria: { hidden: true }) do
            div(class: "transfer-station-marker__half", style: "background-color: #{left}")
            div(class: "transfer-station-marker__half", style: "background-color: #{right}")
          end
        when :depot
          div(
            class: "metro-depot-marker map-legend-depot-marker",
            style: "--depot-color: #{item[:color]}",
            aria: { hidden: true }
          )
        when :bus_stop
          span(class: "map-legend-bus-stop", style: "--legend-stop-color: #{item[:color]}")
        when :bus_stop_selected
          span(class: "map-legend-bus-stop-selected")
        when :bus_dispatch
          div(
            class: "bus-depot-marker map-legend-depot-marker",
            style: "--depot-color: #{item[:color]}",
            aria: { hidden: true }
          )
        when :out_of_station
          div(
            class: "out-of-station-marker map-legend-out-of-station-marker",
            style: "background-color: #{item[:color]}",
            aria: { hidden: true }
          )
        when :angle_station
          div(
            class: "angle-station-marker map-legend-angle-station-marker",
            style: "border-color: #{item[:color]}",
            aria: { hidden: true }
          )
        when :airport_mrt_transfer
          left, right = item[:colors]
          div(class: "transfer-station-marker map-legend-transfer-marker", aria: { hidden: true }) do
            div(class: "transfer-station-marker__half", style: "background-color: #{left}")
            div(class: "transfer-station-marker__half", style: "background-color: #{right}")
          end
        when :express
          div(class: "express-stop-marker", style: "background-color: #{item[:color]}", aria: { hidden: true })
        when :dot
          span(class: "map-legend-dot", style: "background-color: #{item[:color]}")
        when :airport
          span(class: "map-legend-airport", style: "--legend-airport-color: #{item[:color]}")
        when :bike_scale
          span(class: "map-legend-bike-scale", aria: { hidden: true }) do
            span(class: "map-legend-bike-scale__bar")
          end
        end
      end

      def legend_line_swatch_classes(style)
        base = "map-legend-line shrink-0"
        case style
        when :dashed then "#{base} map-legend-line--dashed"
        when :dotted then "#{base} map-legend-line--dotted"
        else "#{base} map-legend-line--solid"
        end
      end

      def render_layers_panel
        div(
          class: "map-layers-panel flex min-h-0 min-w-0 flex-1 flex-col",
          data: { map_target: "layersPanel" }
        ) do
          render RubyUI::Card.new(
            class: "map-ui-panel pointer-events-auto flex h-full min-h-0 flex-col overflow-hidden rounded-none border-0 bg-transparent shadow-none"
          ) do
            div(class: "map-ui-panel__header") do
              render_header
            end
            div(id: "map-layers-panel-body", class: "map-ui-panel__body flex min-h-0 flex-1 flex-col overflow-hidden") do
              render RubyUI::Separator.new
              render_layer_controls
            end
          end
        end
      end

      def render_header
        render RubyUI::CardHeader.new(class: "map-ui-panel__header-inner space-y-3 p-4 pb-3") do
          div(class: "flex items-center justify-between gap-2") do
            div(class: "map-ui-panel__title-block min-w-0") do
              div(class: "flex items-center gap-2") do
                span(class: "map-ui-panel__logo", aria: { hidden: true }) { render_map_icon }
                render RubyUI::CardTitle.new(class: "truncate text-[15px] font-semibold leading-tight tracking-tight") { t("map.title") }
              end
            end
            div(class: "flex shrink-0 items-center gap-1") do
              render_locale_toggle
              render_theme_toggle
              button(
                type: "button",
                class: "map-ui-panel__toggle map-ui-panel__toggle--mobile-only",
                aria: { label: t("js.panel.close") },
                data: { action: "click->map#closeMobileLayers" }
              ) do
                render_close_icon
              end
              button(
                type: "button",
                class: "map-ui-panel__toggle map-ui-panel__toggle--desktop-only",
                aria: {
                  controls: "map-layers-panel-body",
                  expanded: true,
                  label: t("js.panel.collapse")
                },
                data: { action: "click->map#toggleLayersPanel" }
              ) do
                render_chevron_icon
              end
            end
          end
          div(class: "map-sidebar-actions space-y-2") do
            div(class: "grid grid-cols-3 gap-2") do
              render RubyUI::Button.new(
                variant: :outline,
                size: :sm,
                type: :button,
                class: "w-full",
                data: { action: "click->map#resetViewport" }
              ) { t("map.reset_viewport") }
              render_legend_open_button(class_name: "w-full", id: "map-legend-trigger")
              render_basemap_select
            end
            div(class: "grid grid-cols-3 gap-2") do
              render_report_problem_button(class_name: "w-full")
              render RubyUI::Button.new(
                variant: :outline,
                size: :sm,
                type: :button,
                class: "w-full",
                data: { tool: "share", action: "click->map#openShare" }
              ) { t("js.explore.share") }
              render RubyUI::Button.new(
                variant: :outline,
                size: :sm,
                type: :button,
                class: "w-full",
                aria: { pressed: false },
                data: { tool: "street-view", action: "click->map#toggleStreetViewPickMode" }
              ) { t("js.explore.street_view") }
            end
            render RubyUI::Button.new(
              variant: :outline,
              size: :sm,
              type: :button,
              class: "w-full",
              aria: { pressed: false },
              data: { tool: "traffic", action: "click->map#toggleTraffic" }
            ) { t("map.traffic.button") }
          end
        end
      end

      def render_layer_controls
        render RubyUI::CardContent.new(class: "flex min-h-0 flex-1 flex-col overflow-hidden p-0") do
          if plan_page?
            render_plan_controls
          else
            render_lookup_controls
          end
        end
      end

      def render_plan_controls
        div(
          class: "itinerary-planner min-h-0 flex-1 overflow-y-auto px-3 py-3",
          data: { map_target: "itineraryPlanner", labels: itinerary_labels.to_json }
        ) do
          render_itinerary_planner
        end
      end

      def render_lookup_controls
        div(class: "route-search-toolbar shrink-0 space-y-2 border-b border-border/60 px-3 py-3") do
          if @transport_mode == "bike"
            # Each page searches its own content; bikes look up stations by name.
            render_bike_search
          else
            render_layer_search
            render_category_chips
            render_bus_filters
          end
        end

        div(class: "route-results min-h-0 flex-1 overflow-y-auto px-2 py-2", data: { map_target: "routeResults" }) do
          searchable_route_groups.each { |group| render_route_search_section(group) }
        end
      end

      def render_category_chips
        return unless @transport_mode == "rail"

        chips = category_chips.select { |chip| category_available?(chip[:id]) }
        default_id = chips.first&.dig(:id)

        div(
          class: "layer-category-chips flex gap-1.5",
          role: "tablist",
          aria: { label: t("map.categories_aria") },
          data: { default_category: default_id, map_target: "railCategoryChips" }
        ) do
          chips.each do |chip|
            active = chip[:id] == default_id

            button(
              type: "button",
              class: [
                "layer-category-chip inline-flex shrink-0 items-center rounded-full border px-3 py-1 text-[13px] font-semibold transition-colors",
                active ? "layer-category-chip--active" : nil
              ].compact.join(" "),
              role: "tab",
              aria: { selected: active },
              data: {
                map_target: "categoryChip",
                category: chip[:id],
                action: "click->map#selectCategory"
              }
            ) { chip[:label] }
          end
        end
      end

      BUS_TYPE_FILTERS = %w[general trunk express minibus shuttle intercity].freeze
      BUS_COLOR_FILTERS = %w[紅 藍 綠 棕 橘 黃].freeze

      def render_bus_filters
        div(
          class: [
            "bus-filters grid grid-cols-2 gap-1.5",
            @transport_mode == "bus" ? nil : "hidden"
          ].compact.join(" "),
          data: { map_target: "busFilters" }
        ) do
          render_bus_filter_select(:city, bus_city_filter_options)
          render_bus_filter_select(:operator, bus_operator_filter_options)
          render_bus_filter_select(:type, BUS_TYPE_FILTERS.map { |id| { value: id, label: t("map.bus.filters.types.#{id}") } })
          render_bus_filter_select(:color, BUS_COLOR_FILTERS.map { |color| { value: color, label: t("map.bus.filters.colors.#{color}") } })
        end
      end

      def render_bus_filter_select(kind, options)
        select_id = "bus-filter-#{kind}"
        div(class: "min-w-0") do
          label(for: select_id, class: "sr-only") { t("map.bus.filters.#{kind}") }
          select(
            id: select_id,
            class: "h-8 w-full min-w-0 rounded-lg border border-border bg-background px-2 text-xs text-foreground shadow-xs",
            aria: { label: t("map.bus.filters.#{kind}") },
            data: {
              map_target: "busFilter",
              bus_filter: kind,
              action: "change->map#changeBusFilter"
            }
          ) do
            option(value: "") { t("map.bus.filters.all_#{kind}") }
            options.each do |entry|
              option(value: entry[:value], data: entry[:data] || {}) { entry[:label] }
            end
          end
        end
      end

      def bus_city_filter_options
        Geojson::BusCatalog.cities.map do |city|
          { value: city.id, label: t("map.bus.cities.#{city.id}") }
        end
      end

      def bus_operator_filter_options
        entries = Hash.new { |hash, name| hash[name] = [] }
        bus_routes.each do |route|
          entries[route["operator"]] << route if route["operator"].present?
          next if route["operator_2"].blank? || route["operator_2"] == route["operator"]

          entries[route["operator_2"]] << route.merge(
            "operator" => route["operator_2"],
            "operator_en" => route["operator_2_en"]
          )
        end
        entries
          .map { |name, routes|
            {
              value: name,
              label: "#{bus_operator_label(routes.first)} (#{routes.size})",
              data: { cities: routes.map { |route| route["city_id"] }.uniq.join(" ") },
              count: routes.size
            }
          }
          .sort_by { |entry| [ -entry[:count], entry[:value] ] }
      end

      def bus_operator_label(route)
        return route["operator"] unless english_locale?

        route["operator_en"].presence || route["operator"]
      end

      def category_available?(category_id)
        case category_id
        when "metro" then active_metro_systems.any?
        when "tra" then tra_routes.any?
        when "hsr" then hsr_routes.any?
        when "sugar_railway" then sugar_routes.any?
        when "other" then other_routes.any?
        else false
        end
      end

      def searchable_route_groups
        case @transport_mode
        when "bus"
          [ { kind: :bus, category: "bus", system: bus_system, routes: bus_routes } ]
        when "ferry"
          ferry_routes.any? ? [ { kind: :routes, category: "ferry", system: ferry_system, routes: ferry_routes } ] : []
        when "flight"
          flight_routes.any? ? [ { kind: :routes, category: "flight", system: flight_system, routes: flight_routes } ] : []
        when "bike"
          [ { kind: :bike, category: "bike", system: bike_system } ]
        else
          groups = []
          groups << { kind: :metro, category: "metro", system: metro_layer, metro_systems: active_metro_systems } if active_metro_systems.any?
          groups << { kind: :routes, category: "tra", system: tra_system, routes: tra_routes } if tra_routes.any?
          groups << { kind: :routes, category: "hsr", system: hsr_system, routes: hsr_routes } if hsr_routes.any?
          groups << { kind: :routes, category: "sugar_railway", system: sugar_system, routes: sugar_routes } if sugar_routes.any?
          groups << { kind: :routes, category: "other", system: other_system, routes: other_routes } if other_routes.any?
          groups
        end
      end

      def render_route_search_section(group)
        return render_metro_layer_section(group) if group[:kind] == :metro
        return render_bus_layer_section(group) if group[:kind] == :bus
        return render_bike_layer_section(group) if group[:kind] == :bike
        return render_flight_layer_section(group) if group[:category] == "flight"
        return render_ferry_layer_section(group) if group[:category] == "ferry"

        render_transit_layer_section(group)
      end

      def bike_system
        {
          id: "bike",
          label: t("map.layers.bike.label"),
          color: "#16a34a",
          badge: :green,
          description: t("map.layers.bike.description")
        }
      end

      def bike_share_catalog
        Transit::BikeShareCatalog.payload
      end

      def render_bike_search
        div(class: "layer-search") do
          label(for: "bike-search", class: "sr-only") { t("map.youbike.search_placeholder") }
          input(
            id: "bike-search",
            type: "search",
            autocomplete: "off",
            placeholder: t("map.youbike.search_placeholder"),
            class: [
              "flex h-10 w-full rounded-lg border border-border bg-background px-3 py-2 text-sm shadow-xs",
              "placeholder:text-muted-foreground",
              "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring/50 focus-visible:border-ring"
            ].join(" "),
            data: {
              map_target: "youbikeSearchInput",
              action: "input->map#searchYoubikeStations"
            }
          )
          ul(class: "youbike-search-results mt-1 space-y-0.5", data: { map_target: "youbikeSearchResults" })
        end
      end

      def render_bike_layer_section(group)
        system = group[:system]
        div(
          class: "route-search-section mb-3",
          data: {
            map_target: "layerSearchGroup",
            category: "bike",
            search_text: [ system[:label], system[:description] ].compact.join(" ")
          }
        ) do
          render_section_header(system)
          p(class: "px-1 py-1.5 text-xs leading-relaxed text-muted-foreground") {
            t("map.bike.auto_show_hint")
          }
          div(
            class: "bike-sidebar-controls mt-1 px-1",
            data: { map_target: "bikeSidebar" }
          ) do
            div(
              class: "bike-display-chips",
              role: "group",
              aria: { label: t("map.youbike.display_aria") }
            ) do
              [
                [ "rent", t("map.youbike.display_rent") ],
                [ "docks", t("map.youbike.display_docks") ]
              ].each do |mode, label|
                button(
                  type: "button",
                  class: "bike-display-chip",
                  aria: { pressed: mode == "rent" },
                  data: {
                    map_target: "youbikeDisplayChip",
                    youbike_display: mode,
                    action: "click->map#changeYoubikeDisplay"
                  }
                ) { label }
              end
            end
            p(
              class: "bike-sidebar-status",
              data: { map_target: "youbikeStatus" },
              aria: { live: "polite" }
            )
          end
        end
      end

      def render_metro_layer_section(group)
        system = group[:system]
        systems = group[:metro_systems]

        div(
          class: "route-search-section mb-3",
          data: {
            map_target: "layerSearchGroup",
            category: group[:category],
            search_text: metro_layer_search_text(systems)
          }
        ) do
          render_section_header(
            system,
            select_all: {
              id: "all_metro",
              action: "change->map#toggleAllMetro",
              label: t("map.select_all_metro")
            }
          )
          systems.each { |metro_system| render_metro_system_subsection(metro_system) }
        end
      end

      def render_transit_layer_section(group)
        system = group[:system]
        routes = group[:routes]

        div(
          class: "route-search-section mb-3",
          data: {
            map_target: "layerSearchGroup",
            category: group[:category],
            search_text: route_section_search_text(system, routes)
          }
        ) do
          render_section_header(
            system,
            select_all: {
              id: system[:id],
              action: "change->map#toggleMetroSystem",
              metro_system_param: system[:id],
              label: t("map.select_all_system", label: system[:label])
            }
          )
          div(class: "flex flex-col gap-0.5") do
            routes.each { |route| render_route_search_row(route, system:) }
          end
        end
      end

      # Same fold pattern as bus city/operator groups: one collapsible per airline.
      def render_flight_layer_section(group)
        system = group[:system]
        routes = group[:routes]

        div(
          class: "route-search-section mb-3",
          data: {
            map_target: "layerSearchGroup",
            category: "flight",
            search_text: route_section_search_text(system, routes)
          }
        ) do
          render_section_header(
            system,
            select_all: {
              id: system[:id],
              action: "change->map#toggleMetroSystem",
              metro_system_param: system[:id],
              label: t("map.select_all_system", label: system[:label])
            }
          )
          flight_airline_sections(routes).each do |section|
            render_flight_airline_fold(section, system:)
          end
        end
      end

      def flight_airline_sections(routes)
        Transit::FlightScheduleCatalog::AIRLINES.filter_map do |airline_id, airline|
          airline_routes = routes.select { |route| flight_airline_id(route) == airline_id }
          next if airline_routes.empty?

          {
            id: airline_id,
            label: english_locale? ? airline[:name_en] : airline[:name],
            color: airline[:color],
            code: airline[:code],
            routes: airline_routes
          }
        end
      end

      def flight_airline_id(route)
        route["airline_id"].presence || route["id"].to_s.split("_", 2).first
      end

      def render_flight_airline_fold(section, system:)
        route_ids = section[:routes].map { |route| route["id"] }
        search_parts = [
          section[:label],
          section[:code],
          *section[:routes].flat_map { |route|
            [ route["name"], route["name_en"], route["airline"], route["airline_en"], route["id"] ]
          }
        ]

        render RubyUI::Collapsible.new(
          open: true,
          class: "bus-fold bus-fold--operator bus-fold--region mb-1",
          data: {
            map_target: "layerSearchGroup",
            category: "flight",
            search_text: search_parts.compact.join(" ")
          }
        ) do
          div(class: "bus-fold__header flex items-center gap-2 px-1") do
            render RubyUI::CollapsibleTrigger.new(
              class: "bus-fold__trigger flex min-w-0 flex-1 cursor-pointer items-center justify-between gap-2 rounded-md py-1.5 hover:bg-accent/50",
              aria: { expanded: true }
            ) do
              span(class: "flex min-w-0 items-center gap-2") do
                render_fold_chevron
                span(
                  class: "size-2.5 shrink-0 rounded-full",
                  style: "background-color: #{section[:color]}"
                )
                render RubyUI::Text.new(as: "span", size: "2", class: "truncate font-medium leading-tight") {
                  section[:label]
                }
              end
            end
            render_compact_select_all(
              id: "flight-#{section[:id]}",
              action: "click->map#stopCheckboxEvent change->map#toggleRouteGroup",
              route_ids_param: route_ids.join(","),
              label: t("map.select_all_system", label: section[:label])
            )
          end

          render RubyUI::CollapsibleContent.new(class: "hidden overflow-visible pl-3") do
            div(class: "flex flex-col gap-0.5") do
              section[:routes].each { |route| render_route_search_row(route, system:) }
            end
          end
        end
      end

      # Geographic service areas (澎湖／金門／…), not operators.
      def render_ferry_layer_section(group)
        system = group[:system]
        routes = group[:routes]

        div(
          class: "route-search-section mb-3",
          data: {
            map_target: "layerSearchGroup",
            category: "ferry",
            search_text: route_section_search_text(system, routes)
          }
        ) do
          render_section_header(
            system,
            select_all: {
              id: system[:id],
              action: "change->map#toggleMetroSystem",
              metro_system_param: system[:id],
              label: t("map.select_all_system", label: system[:label])
            }
          )
          ferry_region_sections(routes).each do |section|
            render_ferry_region_fold(section, system:)
          end
        end
      end

      def ferry_region_sections(routes)
        grouped = routes.group_by { |route| ferry_region_id(route) }
        Transit::FerryScheduleCatalog::REGION_ORDER.filter_map do |region_id|
          region_routes = grouped[region_id]
          next if region_routes.blank?

          info = Transit::FerryScheduleCatalog::REGIONS.fetch(region_id)
          sample = region_routes.first
          {
            id: region_id,
            label: english_locale? ? info[:name_en] : info[:name],
            color: sample["color"].presence || system_color_for("ferry"),
            routes: region_routes
          }
        end
      end

      def ferry_region_id(route)
        route["region_id"].presence ||
          Transit::FerryScheduleCatalog.region(route["id"])&.fetch(:region_id) ||
          "other"
      end

      def system_color_for(system_id)
        case system_id
        when "ferry" then "#0891b2"
        when "flight" then "#7c3aed"
        else "#666666"
        end
      end

      def render_ferry_region_fold(section, system:)
        route_ids = section[:routes].map { |route| route["id"] }
        search_parts = [
          section[:label],
          *section[:routes].flat_map { |route|
            [
              route["name"], route["name_en"],
              route["region"], route["region_en"],
              route["operator"], route["operator_en"],
              route["id"]
            ]
          }
        ]

        render RubyUI::Collapsible.new(
          open: true,
          class: "bus-fold bus-fold--operator bus-fold--region mb-1",
          data: {
            map_target: "layerSearchGroup",
            category: "ferry",
            search_text: search_parts.compact.join(" ")
          }
        ) do
          div(class: "bus-fold__header flex items-center gap-2 px-1") do
            render RubyUI::CollapsibleTrigger.new(
              class: "bus-fold__trigger flex min-w-0 flex-1 cursor-pointer items-center justify-between gap-2 rounded-md py-1.5 hover:bg-accent/50",
              aria: { expanded: true }
            ) do
              span(class: "flex min-w-0 items-center gap-2") do
                render_fold_chevron
                span(
                  class: "size-2.5 shrink-0 rounded-full",
                  style: "background-color: #{section[:color]}"
                )
                render RubyUI::Text.new(as: "span", size: "2", class: "truncate font-medium leading-tight") {
                  section[:label]
                }
              end
            end
            render_compact_select_all(
              id: "ferry-#{section[:id]}",
              action: "click->map#stopCheckboxEvent change->map#toggleRouteGroup",
              route_ids_param: route_ids.join(","),
              label: t("map.select_all_system", label: section[:label])
            )
          end

          render RubyUI::CollapsibleContent.new(class: "hidden overflow-visible pl-3") do
            div(class: "flex flex-col gap-0.5") do
              section[:routes].each { |route| render_route_search_row(route, system:) }
            end
          end
        end
      end

      def render_section_header(system, select_all: nil)
        div(class: "route-search-section__header mb-1 flex items-center justify-between gap-2 border-b border-border/50 bg-background px-1 py-1.5") do
          span(class: "flex min-w-0 items-center gap-2") do
            span(
              class: "size-2.5 shrink-0 rounded-full",
              style: "background-color: #{system[:color]}"
            )
            render RubyUI::Text.new(
              as: "span",
              size: "3",
              class: "truncate font-semibold leading-tight"
            ) { system[:label] }
          end
          render_compact_select_all(**select_all) if select_all
        end
      end

      def render_bus_layer_section(group)
        system = group[:system]
        routes = group[:routes]
        operators_by_city = Geojson::BusCatalog.operators_by_city(routes)

        div(
          class: "route-search-section mb-3",
          data: {
            map_target: "layerSearchGroup",
            category: "bus",
            search_text: bus_section_search_text(system, routes)
          }
        ) do
          render_section_header(system)
          render_bus_greater_taipei_fold(routes)
          Geojson::BusCatalog.sidebar_cities.each do |city|
            render_bus_city_fold(
              city,
              operators: Array(operators_by_city[city.id]),
              routes:
            )
          end
        end
      end

      def render_bus_greater_taipei_fold(routes)
        city_routes = Geojson::BusCatalog.greater_taipei_routes(routes)
        label = t("map.bus.regions.greater_taipei")
        bands = Geojson::BusCatalog.group_by_hundreds(city_routes)

        render RubyUI::Collapsible.new(
          open: false,
          class: "bus-fold bus-fold--greater-taipei mb-1",
          data: {
            map_target: "layerSearchGroup",
            category: "bus",
            search_text: bus_greater_taipei_search_text(city_routes, bands),
            bus_city: "GreaterTaipei"
          }
        ) do
          div(class: "bus-fold__header flex items-center gap-2 px-1") do
            render RubyUI::CollapsibleTrigger.new(
              class: "bus-fold__trigger flex min-w-0 flex-1 cursor-pointer items-center justify-between gap-2 rounded-md py-1.5 hover:bg-accent/50",
              aria: { expanded: false }
            ) do
              span(class: "flex min-w-0 items-center gap-2") do
                render_fold_chevron
                render RubyUI::Text.new(as: "span", size: "2", class: "truncate font-medium leading-tight") { label }
              end
            end
            unless city_routes.empty?
              render_compact_select_all(
                id: "bus-GreaterTaipei",
                action: "click->map#stopCheckboxEvent change->map#toggleRouteGroup",
                bus_group_param: "GreaterTaipei",
                label: t("map.select_all_bus_city", label: label)
              )
            end
          end

          render RubyUI::CollapsibleContent.new(class: "hidden overflow-visible pl-3") do
            if city_routes.empty?
              p(class: "bus-fold__empty px-1 py-1.5 text-xs text-muted-foreground") { t("map.bus.empty") }
            else
              render_bus_sectioned_bands("GreaterTaipei", city_routes)
            end
          end
        end
      end

      def render_bus_city_fold(city, operators:, routes:)
        city_routes = Geojson::BusCatalog.routes_for(routes, city_id: city.id)
        label = t("map.bus.cities.#{city.id}")

        render RubyUI::Collapsible.new(
          open: false,
          class: "bus-fold mb-1",
          data: {
            map_target: "layerSearchGroup",
            category: "bus",
            search_text: bus_city_search_text(city, operators, city_routes),
            bus_city: city.id
          }
        ) do
          div(class: "bus-fold__header flex items-center gap-2 px-1") do
            render RubyUI::CollapsibleTrigger.new(
              class: "bus-fold__trigger flex min-w-0 flex-1 cursor-pointer items-center justify-between gap-2 rounded-md py-1.5 hover:bg-accent/50",
              aria: { expanded: false }
            ) do
              span(class: "flex min-w-0 items-center gap-2") do
                render_fold_chevron
                render RubyUI::Text.new(as: "span", size: "2", class: "truncate font-medium leading-tight") { label }
              end
            end
            unless city_routes.empty?
              render_compact_select_all(
                id: "bus-#{city.id}",
                action: "click->map#stopCheckboxEvent change->map#toggleRouteGroup",
                bus_group_param: city.id,
                label: t("map.select_all_bus_city", label: label)
              )
            end
          end

          render RubyUI::CollapsibleContent.new(class: "hidden overflow-visible pl-3") do
            if city_routes.empty?
              p(class: "bus-fold__empty px-1 py-1.5 text-xs text-muted-foreground") { t("map.bus.empty") }
            elsif Geojson::BusCatalog.fold_by_operator?(city.id)
              operators.each { |operator| render_bus_operator_fold(city, operator, routes) }
            else
              render_bus_sectioned_bands(city, city_routes)
            end
          end
        end
      end

      def render_bus_sectioned_bands(city, routes)
        Geojson::BusCatalog.group_by_sections(routes).each do |section, payload|
          case section
          when :metro_bus
            render_metro_bus_fold(city, payload)
          when nil
            payload.each do |band, band_routes|
              render_bus_hundreds_fold(city, band, band_routes)
            end
          else
            render_bus_section_fold(city, section, payload)
          end
        end
      end

      def render_metro_bus_fold(city, children)
        city_id = city.respond_to?(:id) ? city.id : city.to_s
        label = t("map.bus.sections.metro_bus")
        search_bands = children.flat_map do |kind, band, routes|
          kind == :band ? [ [ band, routes ] ] : Array(routes)
        end

        render RubyUI::Collapsible.new(
          open: false,
          class: "bus-fold bus-fold--section mb-0.5",
          data: {
            map_target: "layerSearchGroup",
            category: "bus",
            search_text: bus_section_fold_search_text(city_id, label, search_bands),
            bus_city: city_id,
            bus_section: "metro_bus"
          }
        ) do
          div(class: "bus-fold__header flex items-center gap-2") do
            render RubyUI::CollapsibleTrigger.new(
              class: "bus-fold__trigger flex min-w-0 flex-1 cursor-pointer items-center justify-between gap-2 rounded-md px-1 py-1 hover:bg-accent/50",
              aria: { expanded: false }
            ) do
              span(class: "flex min-w-0 items-center gap-2") do
                render_fold_chevron
                render RubyUI::Text.new(as: "span", size: "2", class: "truncate leading-tight") { label }
              end
            end
            render_compact_select_all(
              id: "bus-#{city_id}-section-metro_bus",
              action: "click->map#stopCheckboxEvent change->map#toggleRouteGroup",
              bus_city_param: city_id,
              bus_section_param: "metro_bus",
              label: t("map.select_all_bus_band", label: label)
            )
          end

          render RubyUI::CollapsibleContent.new(class: "hidden overflow-visible pl-3") do
            children.each do |kind, band, routes|
              if kind == :band
                render_bus_hundreds_fold(city, band, routes)
              elsif kind == :section
                render_bus_section_fold(city, band, routes)
              end
            end
          end
        end
      end

      def render_bus_section_fold(city, section, nested_bands)
        city_id = city.respond_to?(:id) ? city.id : city.to_s
        label = t("map.bus.sections.#{section}")
        section_key = section.to_s

        render RubyUI::Collapsible.new(
          open: false,
          class: "bus-fold bus-fold--section mb-0.5",
          data: {
            map_target: "layerSearchGroup",
            category: "bus",
            search_text: bus_section_fold_search_text(city_id, label, nested_bands),
            bus_city: city_id,
            bus_section: section_key
          }
        ) do
          div(class: "bus-fold__header flex items-center gap-2") do
            render RubyUI::CollapsibleTrigger.new(
              class: "bus-fold__trigger flex min-w-0 flex-1 cursor-pointer items-center justify-between gap-2 rounded-md px-1 py-1 hover:bg-accent/50",
              aria: { expanded: false }
            ) do
              span(class: "flex min-w-0 items-center gap-2") do
                render_fold_chevron
                render RubyUI::Text.new(as: "span", size: "2", class: "truncate leading-tight") { label }
              end
            end
            render_compact_select_all(
              id: "bus-#{city_id}-section-#{section_key}",
              action: "click->map#stopCheckboxEvent change->map#toggleRouteGroup",
              bus_city_param: city_id,
              bus_section_param: section_key,
              label: t("map.select_all_bus_band", label: label)
            )
          end

          render RubyUI::CollapsibleContent.new(class: "hidden overflow-visible pl-3") do
            nested_bands.each do |band, band_routes|
              render_bus_hundreds_fold(city, band, band_routes)
            end
          end
        end
      end

      def render_bus_hundreds_fold(city, band, routes)
        city_id = city.respond_to?(:id) ? city.id : city.to_s
        label = bus_hundreds_band_label(band)
        sorted_routes = Geojson::BusCatalog.sort_routes(routes)
        band_key = Geojson::BusCatalog.browse_band_key(band)

        render RubyUI::Collapsible.new(
          open: false,
          class: "bus-fold bus-fold--band mb-0.5",
          data: {
            map_target: "layerSearchGroup",
            category: "bus",
            search_text: bus_hundreds_search_text(city_id, label, sorted_routes, band:),
            bus_city: city_id,
            bus_band: band_key
          }
        ) do
          div(class: "bus-fold__header flex items-center gap-2") do
            render RubyUI::CollapsibleTrigger.new(
              class: "bus-fold__trigger flex min-w-0 flex-1 cursor-pointer items-center justify-between gap-2 rounded-md px-1 py-1 hover:bg-accent/50",
              aria: { expanded: false }
            ) do
              span(class: "flex min-w-0 items-center gap-2") do
                render_fold_chevron
                render RubyUI::Text.new(as: "span", size: "2", class: "truncate leading-tight") { label }
              end
            end
            render_compact_select_all(
              id: "bus-#{city_id}-#{band_key}",
              action: "click->map#stopCheckboxEvent change->map#toggleRouteGroup",
              bus_city_param: city_id,
              bus_band_param: band_key,
              label: t("map.select_all_bus_band", label: label)
            )
          end

          render RubyUI::CollapsibleContent.new(class: "hidden overflow-visible") do
            render_bus_route_bucket(city_id: city_id, band_key: band_key)
          end
        end
      end

      def render_bus_operator_fold(city, operator, routes)
        operator_routes = Geojson::BusCatalog.routes_for(
          routes,
          city_id: city.id,
          operator_id: operator["id"]
        )
        name = localized_operator_name(operator)
        label = bus_operator_fold_label(city, name, operator_routes)

        render RubyUI::Collapsible.new(
          open: false,
          class: "bus-fold bus-fold--operator mb-0.5",
          data: {
            map_target: "layerSearchGroup",
            category: "bus",
            search_text: bus_operator_search_text(city, operator, operator_routes),
            bus_city: city.id,
            bus_operator: operator["id"]
          }
        ) do
          div(class: "bus-fold__header flex items-center gap-2") do
            render RubyUI::CollapsibleTrigger.new(
              class: "bus-fold__trigger flex min-w-0 flex-1 cursor-pointer items-center justify-between gap-2 rounded-md px-1 py-1 hover:bg-accent/50",
              aria: { expanded: false }
            ) do
              span(class: "flex min-w-0 items-center gap-2") do
                render_fold_chevron
                render RubyUI::Text.new(as: "span", size: "2", class: "truncate leading-tight") { label }
              end
            end
            if operator_routes.any?
              render_compact_select_all(
                id: "bus-#{city.id}-#{operator['id']}",
                action: "click->map#stopCheckboxEvent change->map#toggleRouteGroup",
                bus_city_param: city.id,
                bus_operator_param: operator["id"],
                label: t("map.select_all_bus_band", label: label)
              )
            end
          end

          render RubyUI::CollapsibleContent.new(class: "hidden overflow-visible") do
            if operator_routes.empty?
              p(class: "bus-fold__empty px-1 py-1.5 text-xs text-muted-foreground") { t("map.bus.empty") }
            else
              render_bus_route_bucket(city_id: city.id, operator_id: operator["id"])
            end
          end
        end
      end

      def bus_operator_fold_label(city, name, routes)
        return name unless city.id.to_s == "InterCity"

        ranges = Geojson::BusCatalog.operator_ref_ranges(routes)
        return name if ranges.empty?

        t(
          "map.bus.operator_with_ranges",
          name: name,
          ranges: ranges.join(t("map.bus.range_sep"))
        )
      end

      # Defer ~thousands of bus checkbox rows until a band/operator fold opens.
      # Scope keys (city/band/operator) stay tiny; route ids resolve from the bus manifest.
      def render_bus_route_bucket(city_id: nil, band_key: nil, operator_id: nil)
        data = { map_target: "busRouteBucket" }
        data[:bus_city] = city_id if city_id.present?
        data[:bus_band] = band_key if band_key.present?
        data[:bus_operator] = operator_id if operator_id.present?

        div(class: "flex flex-col gap-0.5", data: data) do
          p(
            class: "bus-fold__loading px-2 py-2 text-xs text-muted-foreground",
            data: { bus_bucket_placeholder: true }
          ) { t("map.bus.loading_routes") }
        end
      end

      def render_fold_chevron
        svg(
          xmlns: "http://www.w3.org/2000/svg",
          viewbox: "0 0 24 24",
          fill: "none",
          stroke: "currentColor",
          stroke_width: "2",
          stroke_linecap: "round",
          stroke_linejoin: "round",
          class: "bus-fold__chevron size-3.5 shrink-0 text-muted-foreground",
          aria: { hidden: true }
        ) do |s|
          s.path(d: "m9 6 6 6-6 6")
        end
      end

      def render_compact_select_all(
        id:,
        action:,
        label:,
        metro_system_param: nil,
        route_ids_param: nil,
        bus_group_param: nil,
        bus_city_param: nil,
        bus_band_param: nil,
        bus_section_param: nil,
        bus_operator_param: nil
      )
        scoped = route_ids_param.present? || bus_group_param.present? ||
          bus_city_param.present? || bus_band_param.present? || bus_section_param.present? ||
          bus_operator_param.present?
        checkbox_data = {
          map_target: scoped ? "layerCheckbox routeGroupCheckbox" : "layerCheckbox",
          action: action
        }
        checkbox_data[:map_metro_system_param] = metro_system_param if metro_system_param
        checkbox_data[:map_route_ids_param] = route_ids_param if route_ids_param.present?
        checkbox_data[:map_bus_group_param] = bus_group_param if bus_group_param.present?
        checkbox_data[:map_bus_city_param] = bus_city_param if bus_city_param.present?
        checkbox_data[:map_bus_band_param] = bus_band_param if bus_band_param.present?
        checkbox_data[:map_bus_section_param] = bus_section_param if bus_section_param.present?
        checkbox_data[:map_bus_operator_param] = bus_operator_param if bus_operator_param.present?

        label(class: "inline-flex shrink-0 cursor-pointer items-center gap-1.5 text-xs text-muted-foreground hover:text-foreground") do
          input(
            type: "checkbox",
            id: "layer-#{id}",
            class: layer_checkbox_classes,
            disabled: true,
            aria: { label: label },
            data: checkbox_data
          )
          span { t("map.select_all") }
        end
      end

      def render_metro_system_subsection(system)
        routes = system_routes(system[:id])
        groups = metro_route_groups(system[:id], routes)
        grouped_ids = groups.flat_map { |group| group[:routes].map { |route| route["id"] } }.to_set
        loose_routes = routes.reject { |route| grouped_ids.include?(route["id"]) }

        div(
          class: "route-search-subsection mb-3",
          data: {
            map_target: "layerSearchGroup",
            category: "metro",
            search_text: metro_system_search_text(system)
          }
        ) do
          div(class: "route-search-subsection__header mb-1 flex items-center justify-between gap-2 px-1 py-1") do
            span(class: "flex min-w-0 items-center gap-2") do
              span(
                class: "size-2.5 shrink-0 rounded-full",
                style: "background-color: #{system[:color]}"
              )
              render RubyUI::Text.new(as: "span", size: "2", class: "truncate font-medium leading-tight") do
                system[:label]
              end
            end
            render_compact_select_all(
              id: system[:id],
              action: "change->map#toggleMetroSystem",
              metro_system_param: system[:id],
              label: t("map.select_all_system", label: system[:label])
            )
          end

          div(class: "flex flex-col gap-0.5") do
            groups.each { |group| render_metro_route_group(group, system:) }
            loose_routes.each { |route| render_route_search_row(route, system:) }
          end
        end
      end

      # Nested under a system when branches share a parent that is not itself a map layer
      # (e.g. 淡海輕軌 → 綠山線 / 藍海線).
      def metro_route_groups(system_id, routes)
        return [] unless system_id == "new_taipei_metro"

        children = routes.select { |route| route["branch_of"] == "danhai_lrt" }
        return [] if children.empty?

        [
          {
            id: "danhai_lrt",
            label: t("map.route_groups.danhai_lrt.label"),
            color: Geojson::NewTaipeiMetroCatalog::DANHAI_COLOR,
            routes: children
          }
        ]
      end

      # Collapsible like bus/flight folds: chevron + line thumbnail (parallel
      # branches) in the header, routes indented below.
      def render_metro_route_group(group, system:)
        route_ids = group[:routes].map { |route| route["id"] }
        search_parts = [
          group[:label],
          *group[:routes].flat_map { |route| [ route["name"], route["name_en"], route["id"] ] }
        ]

        render RubyUI::Collapsible.new(
          open: true,
          class: "route-search-group mb-0.5",
          data: {
            map_target: "layerSearchGroup",
            category: "metro",
            search_text: search_parts.compact.join(" ")
          }
        ) do
          div(class: "route-search-group__header mb-0.5 flex items-center justify-between gap-2 px-1 py-1") do
            render RubyUI::CollapsibleTrigger.new(
              class: "bus-fold__trigger flex min-w-0 flex-1 cursor-pointer items-center justify-between gap-2 rounded-md py-1 hover:bg-accent/50",
              aria: { expanded: true }
            ) do
              span(class: "flex min-w-0 items-center gap-2") do
                render_fold_chevron
                span(class: "rail-group-thumb shrink-0", aria: { hidden: true }) do
                  render_legend_parallel_lines([ group[:color], group[:color] ])
                end
                render RubyUI::Text.new(as: "span", size: "2", class: "truncate font-medium leading-tight") do
                  group[:label]
                end
              end
            end
            render_compact_select_all(
              id: group[:id],
              action: "click->map#stopCheckboxEvent change->map#toggleRouteGroup",
              route_ids_param: route_ids.join(","),
              label: t("map.select_all_system", label: group[:label])
            )
          end

          render RubyUI::CollapsibleContent.new(class: "hidden overflow-visible pl-3") do
            div(class: "flex flex-col gap-0.5") do
              group[:routes].each { |route| render_route_search_row(route, system:) }
            end
          end
        end
      end

      def render_route_search_row(route, system:)
        display_name = localized_route_name(route)
        subtitle = route_row_subtitle(route)
        item_data = {
          map_target: "layerSearchItem",
          category: system_category(system),
          route_id: route["id"],
          search_text: route_search_text(route, system)
        }
        if system_category(system) == "bus"
          item_data[:bus_city] = route["city_id"]
          item_data[:bus_operator] = route["operator_id"]
        end

        div(
          class: "route-search-item group flex w-full items-start gap-2 rounded-lg border border-transparent px-2 py-2 transition-colors hover:border-border/60 hover:bg-accent/50",
          data: item_data
        ) do
          input(
            type: "checkbox",
            id: "layer-#{route['id']}",
            class: "#{layer_checkbox_classes} mt-0.5 shrink-0",
            disabled: true,
            aria: { label: t("map.show_on_map", name: display_name) },
            data: {
              map_target: "layerCheckbox",
              action: "click->map#stopCheckboxEvent change->map#toggleLayer",
              map_layer_param: route["id"]
            }
          )

          button(
            type: "button",
            class: "route-search-item__link flex min-w-0 flex-1 items-start gap-2 text-left text-foreground",
            aria: { label: t("map.route_details", name: display_name) },
            data: {
              action: "click->map#selectRoute",
              map_route_id_param: route["id"]
            }
          ) do
            span(
              class: "mt-1.5 size-2.5 shrink-0 rounded-full",
              style: route_swatch_style(route),
              data: frequency_swatch_data(route)
            )
            span(class: "min-w-0 flex-1") do
              span(class: "flex min-w-0 items-center gap-2 overflow-hidden") do
                note_badges = []
                if (off_days = Array(route["off_days"])).any?
                  note_badges << t("js.bus.off_days.#{off_days.uniq.sort.join('_')}")
                end
                if (service_note = I18n.locale.to_s.start_with?("en") ? route["service_note_en"] : route["service_note"]).present?
                  note_badges << service_note
                end
                termini = bus_termini_label(route)
                ref = localized_route_ref(route)

                if route["city_id"].present?
                  # Bus: number + termini + notes share one marquee (no mid-name truncate).
                  span(class: "route-notes-marquee min-w-0 flex-1", data: { controller: "route-notes-marquee" }) do
                    span(class: "route-notes-marquee__track", data: { route_notes_marquee_target: "track" }) do
                      span(class: "route-notes-marquee__group", data: { route_notes_marquee_target: "group" }) do
                        span(class: "shrink-0 text-sm font-medium leading-tight") { display_name }
                        if termini.present?
                          span(class: "route-termini shrink-0", title: termini) { termini }
                        end
                        if ref.present?
                          span(class: "shrink-0 rounded bg-muted px-1.5 py-0.5 text-[10px] font-medium text-muted-foreground") { ref }
                        end
                        note_badges.each do |label|
                          span(class: "route-off-days-badge shrink-0") { label }
                        end
                      end
                    end
                  end
                else
                  span(class: "shrink-0 text-sm font-medium leading-tight") { display_name }
                  if ref.present?
                    span(class: "shrink-0 rounded bg-muted px-1.5 py-0.5 text-[10px] font-medium text-muted-foreground") { ref }
                  end
                  if note_badges.any?
                    span(class: "route-notes-marquee min-w-0", data: { controller: "route-notes-marquee" }) do
                      span(class: "route-notes-marquee__track", data: { route_notes_marquee_target: "track" }) do
                        span(class: "route-notes-marquee__group", data: { route_notes_marquee_target: "group" }) do
                          note_badges.each do |label|
                            span(class: "route-off-days-badge shrink-0") { label }
                          end
                        end
                      end
                    end
                  end
                end
              end
              if subtitle.present?
                render RubyUI::Text.new(as: "span", size: "1", weight: "muted", class: "mt-0.5 line-clamp-2 leading-snug") do
                  subtitle
                end
              end
            end
          end
        end
      end

      def system_category(system)
        case system[:id]
        when "tra" then "tra"
        when "hsr" then "hsr"
        when "sugar_railway" then "sugar_railway"
        when "ferry" then "ferry"
        when "flight" then "flight"
        when "bus" then "bus"
        when "other" then "other"
        else "metro"
        end
      end

      def route_row_subtitle(route)
        parts = []
        parts << t("map.route_notes.airport_mrt") if route["id"] == "airport_mrt"
        parts << t("map.route_notes.airport_mrt_express") if route["id"] == "airport_mrt_express"
        parts << t("map.route_notes.danhai_lushan") if route["id"] == "danhai_lushan"
        parts << t("map.route_notes.danhai_lanhai") if route["id"] == "danhai_lanhai"
        parts << t("map.route_notes.taoyuan_airport_skytrain") if route["id"] == "taoyuan_airport_skytrain"
        if route["via"].present? && route["name"].to_s.exclude?(route["via"])
          parts << if english_locale?
            via = route["via_en"].presence || route["via"]
            via.match?(/\A(via|detour via|extended to|skips)\b/i) ? via : "#{t('js.explore.route_via')} #{via}"
          else
            route["via"].match?(/\A經|繞駛|繞經/) ? route["via"] : "經#{route["via"]}"
          end
        end
        parts.compact.join(" · ")
      end

      def route_search_text(route, system)
        parts = [
          system[:label],
          route["name"],
          route["name_en"],
          route["ref"],
          route["id"]&.tr("_", " "),
          route["operator"],
          route["operator_en"],
          route["operator_2"],
          route["operator_2_en"],
          bus_city_label(route["city_id"])
        ]
        if route["branch_of"] == "danhai_lrt"
          parts.unshift(t("map.route_groups.danhai_lrt.label"), "Danhai LRT")
        end
        parts.concat(Array(route["station_names"])) unless route["city_id"]
        parts.compact.join(" ")
      end

      def route_section_search_text(system, routes)
        texts = [ system[:label], system[:description], system[:id] ]

        routes.each do |route|
          texts.push(
            route["name"],
            route["name_en"],
            route["ref"],
            route["id"],
            *Array(route["station_names"])
          )
        end

        texts.compact.join(" ")
      end

      def active_metro_systems
        metro_systems.select { |system| @routes_manifest.fetch(system[:id], []).any? }
      end

      def tra_routes
        @routes_manifest.fetch("tra", [])
      end

      def hsr_routes
        @routes_manifest.fetch("hsr", [])
      end

      def other_routes
        @routes_manifest.fetch("other", [])
      end

      def ferry_routes
        @routes_manifest.fetch("ferry", [])
      end

      def flight_routes
        @routes_manifest.fetch("flight", [])
      end

      def bus_routes
        @routes_manifest.fetch("bus", [])
      end

      def bus_city_label(city_id)
        return if city_id.blank?

        t("map.bus.cities.#{city_id}", default: city_id)
      end

      def localized_operator_name(operator)
        if english_locale?
          operator["name_en"].presence || operator["name"]
        else
          operator["name"]
        end
      end

      # Fold search_text is only for matching/expanding group chrome. Route names
      # live on each row's search_text; dumping every bus name here bloated the
      # dashboard HTML to multi‑MB and stalled checkbox unlock during boot.
      def bus_greater_taipei_search_text(_routes, bands)
        texts = [
          t("map.bus.regions.greater_taipei"),
          t("map.bus.cities.Taipei"),
          t("map.bus.cities.NewTaipei"),
          "Taipei",
          "NewTaipei",
          *bus_section_labels_for(bands)
        ]
        Array(bands).each do |band, _band_routes|
          texts << bus_hundreds_band_label(band)
        end
        texts.compact.join(" ")
      end

      def bus_city_search_text(city, operators, routes)
        bands = Geojson::BusCatalog.fold_by_hundreds?(city.id) ? Geojson::BusCatalog.group_by_hundreds(routes) : []
        band_labels = bands.map { |band, _routes| bus_hundreds_band_label(band) }

        [
          t("map.bus.cities.#{city.id}"),
          city.id,
          *bus_section_labels_for(bands),
          *band_labels,
          *operators.flat_map { |operator| [ operator["name"], operator["name_en"], operator["id"] ] }
        ].compact.join(" ")
      end

      def bus_section_labels_for(bands)
        Array(bands).filter_map { |band, _routes| Geojson::BusCatalog.band_section(band) }
          .uniq
          .map { |section| t("map.bus.sections.#{section}") }
      end

      def bus_hundreds_band_label(band)
        return Geojson::BusCatalog.hundreds_band_label(band) if band.is_a?(Integer)

        t("map.bus.bands.#{band}")
      end

      def bus_section_fold_search_text(city_id, label, nested_bands)
        city_label = if city_id == "GreaterTaipei"
          t("map.bus.regions.greater_taipei")
        else
          t("map.bus.cities.#{city_id}")
        end

        nested_labels = Array(nested_bands).flat_map do |band, _routes|
          [
            bus_hundreds_band_label(band),
            (nested = Geojson::BusCatalog.band_nested_section(band)) && t("map.bus.sections.#{nested}")
          ]
        end

        [
          city_label,
          city_id,
          label,
          *nested_labels
        ].compact.join(" ")
      end

      def bus_hundreds_search_text(city, label, _routes, band: nil)
        city_id = city.respond_to?(:id) ? city.id : city.to_s
        city_label = if city_id == "GreaterTaipei"
          t("map.bus.regions.greater_taipei")
        else
          t("map.bus.cities.#{city_id}")
        end
        section = band && Geojson::BusCatalog.band_section(band)
        section_label = section && t("map.bus.sections.#{section}")

        [
          city_label,
          city_id,
          section_label,
          label,
          label.to_s.tr("–", "-")
        ].compact.join(" ")
      end

      def bus_operator_search_text(city, operator, routes)
        ranges = city.id.to_s == "InterCity" ? Geojson::BusCatalog.operator_ref_ranges(routes) : []
        [
          t("map.bus.cities.#{city.id}"),
          city.id,
          operator["name"],
          operator["name_en"],
          operator["id"],
          *ranges
        ].compact.join(" ")
      end

      def bus_section_search_text(system, _routes)
        [
          system[:label],
          system[:description],
          t("map.categories.bus"),
          t("map.bus.cities.InterCity"),
          t("map.bus.regions.greater_taipei"),
          t("map.bus.other_band"),
          *Geojson::BusCatalog::SPECIAL_BAND_ORDER.map { |band| t("map.bus.bands.#{band}") },
          *Geojson::BusCatalog.cities.flat_map { |city| [ t("map.bus.cities.#{city.id}"), city.id ] }
        ].compact.join(" ")
      end

      def bus_route_ids_param(routes)
        Array(routes).filter_map { |route| route["id"].presence }.join(",")
      end

      def sugar_routes
        @routes_manifest.fetch("sugar_railway", [])
      end

      def layer_checkbox_classes
        [
          "peer h-4 w-4 shrink-0 rounded-sm border border-input ring-offset-background accent-primary",
          "disabled:cursor-not-allowed disabled:opacity-50",
          "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2",
          "relative z-10"
        ].join(" ")
      end

      def traffic_labels
        %i[title smooth busy heavy jam closed speed minutes updated source loading unavailable roads_missing roads_paused roads_error zoom_hint].index_with do |key|
          t("map.traffic.#{key}")
        end
      end

      def youbike_labels
        %i[
          toggle button zoom_in count truncated stale error open closed rent return
          geofence ordinary ebike bikes docks capacity capacity_docks unavailable
          yb2 electric display_aria display_rent display_docks updated formerly
          search_placeholder search_loading search_no_results search_error
        ].index_with do |key|
          t("map.youbike.#{key}")
        end
      end

      def itinerary_labels
        {
          picking: t("map.itinerary.picking"),
          map_point: t("map.itinerary.map_point"),
          empty: t("map.itinerary.empty"),
          failed: t("map.itinerary.failed"),
          working: t("map.itinerary.working"),
          walk: t("map.itinerary.walk"),
          bike_pickup: t("map.itinerary.bike_pickup"),
          bike_drop: t("map.itinerary.bike_drop"),
          minutes: t("map.itinerary.minutes"),
          transfers: t("map.itinerary.transfers"),
          no_transfer: t("map.itinerary.no_transfer"),
          later: t("map.itinerary.later"),
          headway_every: t("map.itinerary.headway_every"),
          stops: t("map.itinerary.stops"),
          trains: t("map.itinerary.trains"),
          more_trains: t("map.itinerary.more_trains"),
          options: t("map.itinerary.options"),
          options_selected: t("map.itinerary.options_selected"),
          continues_from: t("map.itinerary.continues_from"),
          stage_covered: t("map.itinerary.stage_covered"),
          list_sep: t("map.list_sep"),
          details: t("map.itinerary.details"),
          fare: t("map.itinerary.fare"),
          fare_total: t("map.itinerary.fare_total"),
          fare_free: t("map.itinerary.fare_free"),
          fare_adult: t("map.itinerary.fare_adult"),
          fare_currency: t("map.itinerary.fare_currency"),
          fare_estimate: t("map.itinerary.fare_estimate"),
          fare_totals: t("map.itinerary.fare_totals"),
          fare_discount_note: t("map.itinerary.fare_discount_note"),
          fare_passenger: %w[adult student child senior disabled].index_with { |key| t("map.itinerary.fare_passenger.#{key}") },
          fare_unavailable: t("map.itinerary.fare_unavailable"),
          fare_taxi: t("map.itinerary.fare_taxi"),
          fare_taxi_note: t("map.itinerary.fare_taxi_note"),
          arrive: t("map.itinerary.arrive"),
          segment_arrive: t("map.itinerary.segment_arrive"),
          segment_go: t("map.itinerary.segment_go"),
          segment_choice: t("map.itinerary.segment_choice"),
          segment_transfer: t("map.itinerary.segment_transfer"),
          segment_egress: t("map.itinerary.segment_egress"),
          profiles: {
            earliest: t("map.itinerary.profiles.earliest"),
            fewer_transfers: t("map.itinerary.profiles.fewer_transfers"),
            less_walking: t("map.itinerary.profiles.less_walking"),
            alternate: t("map.itinerary.profiles.alternate"),
            coach: t("map.itinerary.profiles.coach"),
            mix: t("map.itinerary.profiles.mix"),
            bike: t("map.itinerary.profiles.bike"),
            walk: t("map.itinerary.profiles.walk"),
            shuttle: t("map.itinerary.profiles.shuttle")
          },
          origin: t("map.itinerary.origin"),
          destination: t("map.itinerary.destination"),
          origin_placeholder: t("map.itinerary.origin_placeholder"),
          destination_placeholder: t("map.itinerary.destination_placeholder"),
          via_placeholder: t("map.itinerary.via_placeholder"),
          via_label: t("map.itinerary.via_label", n: "%{n}"),
          searching: t("map.itinerary.searching"),
          searching_landmarks: t("map.itinerary.searching_landmarks"),
          no_places: t("map.itinerary.no_places"),
          pick_from_list: t("map.itinerary.pick_from_list"),
          via_limit: t("map.itinerary.via_limit"),
          max_vias: Transit::Itinerary::TripPlanner::MAX_VIAS,
          trip_leg: t("map.itinerary.trip_leg"),
          trip_total: t("map.itinerary.trip_total"),
          trip_total_no_stay: t("map.itinerary.trip_total_no_stay"),
          trip_stay: t("map.itinerary.trip_stay"),
          trip_failed: t("map.itinerary.trip_failed"),
          trip_working: t("map.itinerary.trip_working"),
          refining: t("map.itinerary.refining"),
          motion_sickness_badge: t("map.itinerary.motion_sickness_badge"),
          motion_sickness_note: t("map.itinerary.motion_sickness_note"),
          hours_minutes: t("map.itinerary.hours_minutes")
        }
      end

      def render_itinerary_planner
        depart = Time.zone.now.change(sec: 0)

        form(class: "itinerary-planner__form", data: { action: "submit->map#planItinerary" }) do
          render_itinerary_stops
          label(for: "itinerary-depart", class: "itinerary-planner__label") { t("map.itinerary.depart") }
          input(
            id: "itinerary-depart",
            type: "datetime-local",
            value: depart.strftime("%Y-%m-%dT%H:%M"),
            class: "itinerary-planner__input",
            data: { map_target: "itineraryDepart" }
          )
          render_itinerary_modes
          div(class: "itinerary-planner__actions") do
            button(type: "submit", class: "itinerary-planner__plan", disabled: true, data: { map_target: "itineraryPlanButton" }) { t("map.itinerary.plan") }
            button(type: "button", class: "itinerary-planner__minor", data: { action: "click->map#locateItineraryOrigin" }) { t("map.itinerary.locate") }
          end
          p(class: "itinerary-planner__status", data: { map_target: "itineraryStatus" }, aria: { live: "polite" })
          ol(class: "itinerary-trip hidden", data: { map_target: "itineraryTrip" })
          ol(class: "itinerary-results", data: { map_target: "itineraryResults" })
        end
      end

      # Origin, vias and destination share one row layout; drag the handle to reorder.
      def render_itinerary_stops
        div(class: "itinerary-stops", data: { map_target: "itineraryStops" }) do
          render_itinerary_stop_row(kind: "origin")
          render_itinerary_stop_row(kind: "destination")
        end
        div(class: "itinerary-stops__add") do
          button(
            type: "button",
            class: "itinerary-planner__minor",
            data: { map_target: "itineraryViaAdd", action: "click->map#addItineraryVia" }
          ) { "＋ #{t('map.itinerary.via_add')}" }
        end
        p(class: "itinerary-modes__hint") { t("map.itinerary.via_hint") }
        template(data: { map_target: "itineraryViaTemplate" }) do
          render_itinerary_stop_row(kind: "via", index: 1)
        end
      end

      def render_itinerary_stop_row(kind:, index: nil)
        label_text = case kind
        when "origin" then t("map.itinerary.origin")
        when "destination" then t("map.itinerary.destination")
        else t("map.itinerary.via_label", n: index || 1)
        end
        placeholder = case kind
        when "origin" then t("map.itinerary.origin_placeholder")
        when "destination" then t("map.itinerary.destination_placeholder")
        else t("map.itinerary.via_placeholder")
        end
        input_id = case kind
        when "origin" then "itinerary-origin"
        when "destination" then "itinerary-destination"
        end

        div(
          class: "itinerary-stop",
          data: { role: "stop", kind: kind }
        ) do
          div(
            class: "itinerary-stop__handle",
            role: "button",
            tabindex: "0",
            aria: { label: t("map.itinerary.stop_handle") },
            data: {
              role: "stop-handle",
              action: "pointerdown->map#startItineraryStopDrag"
            }
          ) do
            span(aria: { hidden: true })
            span(aria: { hidden: true })
            span(aria: { hidden: true })
          end
          div(class: "itinerary-stop__main") do
            div(class: "itinerary-stop__heading") do
              label_attrs = {
                class: "itinerary-planner__label",
                data: { role: "stop-label", format: t("map.itinerary.via_label", n: "%{n}") }
              }
              label_attrs[:for] = input_id if input_id
              label(**label_attrs) { label_text }
              label(class: "itinerary-stop__stay", data: { role: "stop-stay-wrap" }, hidden: kind != "via") do
                span { t("map.itinerary.via_stay") }
                input(
                  type: "number", min: 0, max: Transit::Itinerary::TripPlanner::MAX_STAY_MINUTES, step: 5,
                  value: Transit::Itinerary::TripPlanner::DEFAULT_STAY_MINUTES,
                  inputmode: "numeric", class: "itinerary-planner__input itinerary-stop__minutes",
                  data: { role: "stop-stay" }
                )
                span { t("map.itinerary.via_stay_unit") }
              end
            end
            div(class: "itinerary-stop__fields") do
              div(class: "itinerary-stop__input relative") do
                input_attrs = {
                  type: "text",
                  autocomplete: "off",
                  placeholder: placeholder,
                  class: "itinerary-planner__input",
                  data: {
                    role: "stop-place",
                    action: "input->map#suggestItineraryPlace focus->map#suggestItineraryPlace keydown.down->map#focusItinerarySuggest"
                  }
                }
                input_attrs[:id] = input_id if input_id
                input(**input_attrs)
                ul(class: "itinerary-suggest hidden", data: { role: "stop-suggest" })
              end
              button(
                type: "button",
                class: "itinerary-planner__minor itinerary-stop__pick",
                data: { action: "click->map#pickItineraryStop" }
              ) { t("map.itinerary.via_pick") }
              button(
                type: "button",
                class: "itinerary-planner__minor itinerary-stop__remove",
                hidden: kind != "via",
                data: { role: "stop-remove", action: "click->map#removeItineraryVia" }
              ) { t("map.itinerary.via_remove") }
            end
          end
        end
      end

      # Preferred transport modes: only checked ones are used by the router.
      # Taxi / shuttle is a separate opt-in (default off).
      def render_itinerary_modes
        fieldset(class: "itinerary-modes") do
          legend(class: "itinerary-planner__label") { t("map.itinerary.modes_label") }
          div(class: "mode-chips") do
            Transit::Itinerary::Router::MODES.each do |mode|
              label(class: "mode-chip") do
                input(
                  type: "checkbox", value: mode, checked: true, class: "sr-only",
                  data: { map_target: "itineraryMode", action: "change->map#changeItineraryMode" }
                )
                span { t("map.itinerary.kinds.#{mode}") }
              end
            end
          end
          p(class: "itinerary-modes__hint") { t("map.itinerary.modes_hint") }
          label(class: "mode-chip itinerary-modes__taxi") do
            input(
              type: "checkbox", checked: false, class: "sr-only",
              data: { map_target: "itineraryAllowTaxi", action: "change->map#changeItineraryAllowTaxi" }
            )
            span { t("map.itinerary.allow_taxi") }
          end
          p(class: "itinerary-modes__hint") { t("map.itinerary.allow_taxi_hint") }
        end
      end

      def layer_search_placeholder(mode)
        t("map.search_placeholder_#{mode}", default: t("map.search_placeholder"))
      end

      def render_layer_search
        div(class: "layer-search") do
          label(for: "layer-search", class: "sr-only") { t("map.search_label") }
          div(class: "relative") do
            span(class: "pointer-events-none absolute inset-y-0 left-3 flex items-center text-muted-foreground", aria: { hidden: true }) do
              render_search_icon
            end
            input(
              type: "search",
              id: "layer-search",
              placeholder: layer_search_placeholder(@transport_mode),
              autocomplete: "off",
              role: (@transport_mode == "bus" ? "combobox" : "searchbox"),
              aria: (@transport_mode == "bus" ? { autocomplete: "list", controls: "stop-search-list", expanded: false } : {}),
              class: [
                "flex h-10 w-full rounded-lg border border-border bg-background py-2 pl-9 pr-9 text-sm shadow-xs",
                "placeholder:text-muted-foreground",
                "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring/50 focus-visible:border-ring"
              ].join(" "),
              data: {
                map_target: "layerSearchInput",
                rail_placeholder: layer_search_placeholder("rail"),
                bus_placeholder: layer_search_placeholder("bus"),
                ferry_placeholder: layer_search_placeholder("ferry"),
                flight_placeholder: layer_search_placeholder("flight"),
                action: "compositionend->map#filterLayers input->map#filterLayers search->map#filterLayers keydown.esc->map#clearLayerSearch keydown.down->map#focusStopSearch"
              }
            )
            button(
              type: "button",
              class: "absolute inset-y-0 right-1 hidden rounded-md px-2 text-xs text-muted-foreground hover:bg-accent hover:text-foreground",
              aria: { label: t("map.clear_search") },
              data: {
                map_target: "layerSearchClear",
                action: "click->map#clearLayerSearch"
              }
            ) { t("map.clear") }
          end
          render_bus_stop_search if @transport_mode == "bus"
          p(
            class: "hidden px-2 text-xs text-muted-foreground",
            data: { map_target: "layerSearchEmpty" }
          ) { t("map.no_results") }
        end
      end

      # Bus stops + places only make sense on the bus page.
      def render_bus_stop_search
        div(
          id: "stop-search",
          class: "stop-search hidden",
          hidden: true,
          data: { map_target: "stopSearch" }
        ) do
          p(class: "stop-search__label") { t("map.stop_search.heading") }
          ul(
            id: "stop-search-list",
            class: "stop-search__list",
            role: "listbox",
            aria: { label: t("map.stop_search.heading") },
            data: { map_target: "stopSearchList" }
          )
        end
      end

      def system_routes(system_id)
        @routes_manifest.fetch(system_id, [])
      end

      def route_display_color(route)
        return "#0073B7" if route["id"] == "airport_mrt"
        return "#6A2C91" if route["id"] == "airport_mrt_express"

        route["color"]
      end

      def route_swatch_style(route)
        color = route_display_color(route)
        second = route["color_2"].presence
        return "background-color: #{color}" if second.blank?

        "background-image: linear-gradient(90deg, #{color} 50%, #{second} 50%)"
      end

      def frequency_swatch_data(route)
        return {} if route["city_id"].blank?

        data = {
          frequency_swatch: "1",
          frequency_color: route_display_color(route),
          frequency_city: route["city_id"]
        }
        data[:frequency_color_2] = route["color_2"] if route["color_2"].present?
        trips = frequency_trips_for(route)
        data[:frequency_trips] = trips if trips.present?
        data[:frequency_holiday_trips] = route["holiday_trips"] if route["holiday_trips"].present?
        data[:frequency_weekday_trips] = route["daily_trips"] if route["daily_trips"].present?
        data
      end

      def frequency_trips_for(route)
        if bus_frequency_holiday_today? && route["holiday_trips"].present?
          route["holiday_trips"]
        else
          route["daily_trips"]
        end
      end

      def bus_frequency_holiday_today?(date = Time.zone.today)
        Transit::TaiwanHolidayCalendar.new.day_off?(date)
      rescue StandardError
        date.saturday? || date.sunday?
      end

      def metro_system_search_text(system)
        routes = system_routes(system[:id])
        texts = [ system[:label], system[:description], system[:id] ]

        routes.each do |route|
          texts.push(
            route["name"],
            route["name_en"],
            route["ref"],
            route["id"],
            *Array(route["station_names"])
          )
        end

        texts.compact.join(" ")
      end

      def metro_layer_search_text(systems)
        texts = [
          metro_layer[:label],
          metro_layer[:description],
          t("map.categories.metro"),
          "LRT",
          "輕軌"
        ]

        systems.each do |system|
          texts << metro_system_search_text(system)
        end

        texts.compact.join(" ")
      end

      def render_search_icon
        svg(
          xmlns: "http://www.w3.org/2000/svg",
          viewbox: "0 0 24 24",
          fill: "none",
          stroke: "currentColor",
          stroke_width: "2",
          stroke_linecap: "round",
          stroke_linejoin: "round",
          class: "size-3.5"
        ) do |s|
          s.circle(cx: "11", cy: "11", r: "8")
          s.path(d: "m21 21-4.3-4.3")
        end
      end

      def render_chevron_icon
        svg(
          xmlns: "http://www.w3.org/2000/svg",
          viewbox: "0 0 24 24",
          fill: "none",
          stroke: "currentColor",
          stroke_width: "2",
          stroke_linecap: "round",
          stroke_linejoin: "round",
          class: "map-ui-panel__chevron size-4"
        ) do |s|
          s.path(d: "m6 9 6 6 6-6")
        end
      end

      def render_close_icon
        svg(
          xmlns: "http://www.w3.org/2000/svg",
          viewbox: "0 0 24 24",
          fill: "none",
          stroke: "currentColor",
          stroke_width: "2",
          stroke_linecap: "round",
          stroke_linejoin: "round",
          class: "size-4"
        ) do |s|
          s.path(d: "M18 6 6 18")
          s.path(d: "m6 6 12 12")
        end
      end
    end
  end
end
