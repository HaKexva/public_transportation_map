# frozen_string_literal: true

class Views::Base < Components::Base
  # The `Views::Base` is an abstract class for all your views.

  # By default, it inherits from `Components::Base`, but you
  # can change that to `Phlex::HTML` if you want to keep views and
  # components independent.

  # More caching options at https://www.phlex.fun/components/caching
  def cache_store = Rails.cache

  # public/ geojson indexes are Cache-Control:max-age long-lived; bust when mtime changes.
  def static_geojson_url(relative_path)
    path = Rails.public_path.join(relative_path.delete_prefix("/"))
    version = path.exist? ? path.mtime.to_i : 0
    "/#{relative_path.delete_prefix("/")}?v=#{version}"
  end

  def carto_api_key
    ENV["CARTO_API_KEY"].to_s.strip
  end

  def google_maps_api_key
    GoogleMaps.api_key.to_s.strip
  end

  def english_locale?
    I18n.locale.to_s == "en"
  end

  # Route-number badge. Chinese refs (紅1, 幸福來義10路) read as the English name
  # without its via part, and are dropped when that just repeats the name.
  # A bus whose number is already the route name does not need the gray badge.
  def localized_route_ref(route)
    ref = route["ref"].to_s
    name = localized_route_name(route).to_s
    return if route["city_id"].present? && ref.present? && ref == name
    return ref unless english_locale? && ref.match?(/\p{Han}/) && route["name_en"].present?

    short = route["name_en"].sub(/\s*\([^()]*\)\s*\z/, "")
    short unless short == name
  end

  def localized_route_name(route)
    name = if english_locale?
      route["name_en"].presence || route["name"]
    else
      route["name"]
    end

    if route["city_id"].to_s == "Taoyuan"
      note = Geojson::BusCatalog.taoyuan_trunk_name(route["ref"])
      if note.present? && !name.to_s.include?(note)
        name = "#{name}（#{note}）"
      end
    end

    trunk_note = Geojson::BusCatalog.taipei_trunk_former_note(route["ref"])
    if trunk_note.present? && !name.to_s.include?(trunk_note)
      name = "#{name}（#{trunk_note}）"
    end

    name
  end

  # Official bus caption, beside the route number: 起站－迄站.
  def bus_termini_label(route)
    return if route["city_id"].blank?

    from, to = if english_locale?
      [ route["departure_en"].presence || route["departure"], route["destination_en"].presence || route["destination"] ]
    else
      [ route["departure"], route["destination"] ]
    end
    from = normalize_bus_terminus_name(from)
    to = normalize_bus_terminus_name(to)
    return if from.blank? || to.blank?
    return from if from == to

    english_locale? ? "#{from} – #{to}" : "#{from}－#{to}"
  end

  # Display-only terminus aliases (stop poles / TDX names stay unchanged).
  def normalize_bus_terminus_name(name)
    text = name.to_s
    return text if text.blank?

    # 南港花園社區一/二/… are the same terminus for display; drop the unit number.
    text = text.sub(/\A南港花園社區[一二三四五六七八九十\d]+\z/u, "南港花園社區")
    text = text.sub(/\ANangang Garden Community\s*[0-9IVXivx]+\z/i, "Nangang Garden Community")
    text = text.sub(/\ANanGang Public Housing\s*[0-9IVXivx]+\z/i, "Nangang Garden Community")
    # Buses that TDX ends at 萬坪公園 serve the Banqiao MRT side for riders.
    text = "捷運板橋站" if text == "萬坪公園"
    text = "MRT Banqiao Sta." if text.match?(/\AWanping Park\z/i)
    text
  end

  # Parent folds above a bus route in the layer list, e.g. 新北市 › 900-999.
  def bus_browse_path_parts(route)
    city_id = route["city_id"].to_s
    return [] if city_id.blank?

    parts = []
    if city_id == "InterCity"
      parts << t("map.bus.cities.InterCity")
      operator = english_locale? ? route["operator_en"].presence || route["operator"] : route["operator"]
      parts << operator if operator.present?
    else
      parts << t("map.bus.cities.#{city_id}", default: city_id)
      band = Geojson::BusCatalog.browse_band(route["ref"], city_id: city_id)
      band_label = if band.is_a?(Integer)
        Geojson::BusCatalog.hundreds_band_label(band)
      elsif band.present?
        t("map.bus.bands.#{band}", default: t("map.bus.other_band"))
      end
      parts << band_label if band_label.present?
    end
    parts.compact
  end

  def bus_browse_path(route)
    bus_browse_path_parts(route).join(" › ").presence
  end

  def render_locale_toggle
    current = I18n.locale.to_s

    button(
      type: "button",
      class: "locale-toggle inline-flex shrink-0 items-center rounded-lg border border-border bg-muted/50 p-0.5",
      aria: { label: t("locale.toggle") },
      data: {
        controller: "locale-toggle",
        action: "click->locale-toggle#toggle"
      }
    ) do
      span(
        class: "locale-toggle-button",
        aria: { hidden: true, pressed: (current == "zh-TW").to_s }
      ) { "中" }
      span(
        class: "locale-toggle-button",
        aria: { hidden: true, pressed: (current == "en").to_s }
      ) { "EN" }
    end
  end

  def render_cancel_route_display_button(toggle: false)
    data = {
      map_target: "cancelRouteDisplay",
      action: "click->map#cancelRouteDisplay",
      label_hide: t("route.cancel_display")
    }
    data[:label_show] = t("route.show_route") if toggle

    button(
      type: "button",
      class: "route-display-cancel shrink-0 whitespace-nowrap rounded-md border border-border bg-background px-2 py-1 text-xs font-medium text-foreground transition-colors hover:bg-accent",
      data: data
    ) { t("route.cancel_display") }
  end

  def render_route_view_switcher(views: nil)
    views ||= [
      [ "map", t("route.view_modes.map") ],
      [ "official", t("route.view_modes.official") ]
    ]
    nav(
      class: "route-view-switcher mt-2 inline-flex rounded-lg border border-border bg-muted/60 p-0.5",
      role: "tablist",
      aria: { label: t("route.view_modes.aria") }
    ) do
      views.each do |view, label|
        selected = view == "map"
        button(
          type: "button",
          class: [
            "whitespace-nowrap rounded-md px-2.5 py-1 text-xs font-medium",
            selected ? "bg-background text-foreground shadow-xs" : "text-muted-foreground"
          ].join(" "),
          role: "tab",
          aria: { selected: selected.to_s },
          data: {
            map_target: "routeViewTab",
            view: view,
            action: "click->map#switchRouteView",
            map_view_param: view
          }
        ) { label }
      end
    end
  end

  def render_official_route_panel
    div(
      class: "route-official-panel hidden min-h-0 flex-1 flex-col overflow-y-auto bg-background p-4",
      data: { map_target: "routeOfficialPanel" }
    ) do
      a(
        href: "#",
        target: "_blank",
        rel: "noreferrer noopener",
        class: "route-official-panel__link hidden",
        data: { map_target: "routeOfficialLink" }
      ) do
        img(
          class: "route-official-panel__image mx-auto max-h-full max-w-full object-contain",
          data: { map_target: "routeOfficialImage" },
          alt: ""
        )
      end
      # Ferry (and other water routes) rarely have a published schematic image —
      # draw the track from GeoJSON here so the 路線圖 tab is never blank.
      div(
        class: "route-official-panel__schematic hidden mx-auto w-full max-w-sm",
        data: { map_target: "routeOfficialSchematic" },
        aria: { hidden: true }
      )
      p(
        class: "hidden px-2 py-8 text-center text-sm text-muted-foreground",
        data: { map_target: "routeOfficialEmpty" }
      ) { t("route.official_map_missing") }
      p(
        class: "route-official-panel__source mt-3 text-center text-[11px] text-muted-foreground",
        data: { map_target: "routeOfficialSource" }
      ) { t("route.official_map_source") }
    end
  end

  def render_time_scrubber
    div(
      class: "time-scrubber time-scrubber--collapsed",
      data: {
        controller: "time-scrubber",
        time_scrubber_target: "panel"
      },
      role: "region",
      aria: { label: t("map.time_scrubber.aria") }
    ) do
      div(
        class: "time-scrubber__bar",
        data: { action: "pointerdown->time-scrubber#startPanelDrag" }
      ) do
        div(class: "time-scrubber__clock") do
          button(
            type: "button",
            class: "time-scrubber__date",
            data: {
              time_scrubber_target: "dateLabel",
              action: "time-scrubber#openDatePicker"
            },
            aria: { label: t("map.time_scrubber.date_aria") }
          )
          span(class: "time-scrubber__sep", aria: { hidden: true }) { "·" }
          span(class: "time-scrubber__time", data: { time_scrubber_target: "timeLabel" })
        end

        div(
          class: "time-scrubber__regions",
          role: "group",
          aria: { label: t("map.regions.aria") },
          data: { map_target: "regionSwitcher" }
        ) do
          %w[north central south east].each do |region_id|
            button(
              type: "button",
              class: "time-scrubber__btn time-scrubber__region",
              aria: { pressed: region_id == "north" },
              data: {
                map_target: "regionChip",
                region_id: region_id,
                action: "click->map#selectViewRegion"
              }
            ) { t("map.regions.#{region_id}") }
          end
        end

        label(class: "time-scrubber__slider-label time-scrubber__slider-label--bar") do
          span(class: "sr-only") { t("map.time_scrubber.scrub_aria") }
          input(
            type: "range",
            class: "time-scrubber__slider",
            min: "0",
            max: "1439",
            step: "1",
            value: "0",
            data: {
              time_scrubber_target: "slider",
              action: "input->time-scrubber#scrub change->time-scrubber#scrub"
            }
          )
        end

        div(class: "time-scrubber__bar-controls") do
          button(
            type: "button",
            class: "time-scrubber__btn",
            data: {
              action: "time-scrubber#togglePlay",
              time_scrubber_target: "playButton"
            },
            aria: { pressed: "false" }
          ) { t("map.time_scrubber.play") }

          label(class: "time-scrubber__speed") do
            span(class: "sr-only") { t("map.time_scrubber.speed_aria") }
            select(
              class: "time-scrubber__speed-select",
              data: {
                time_scrubber_target: "speedSelect",
                action: "change->time-scrubber#changeSpeed"
              },
              aria: { label: t("map.time_scrubber.speed_aria") }
            ) do
              [
                [ 1, t("map.time_scrubber.speed_1x") ],
                [ 2, t("map.time_scrubber.speed_2x") ],
                [ 5, t("map.time_scrubber.speed_5x") ],
                [ 10, t("map.time_scrubber.speed_10x") ],
                [ 30, t("map.time_scrubber.speed_30x") ],
                [ 60, t("map.time_scrubber.speed_60x") ]
              ].each do |value, label|
                option(value: value) { label }
              end
            end
          end

          button(
            type: "button",
            class: "time-scrubber__btn time-scrubber__expand",
            data: {
              action: "time-scrubber#toggleExpanded",
              time_scrubber_target: "expandButton"
            },
            aria: { expanded: "false", label: t("map.time_scrubber.expand") }
          ) { t("map.time_scrubber.expand") }
        end
      end

      div(class: "time-scrubber__details", data: { time_scrubber_target: "details" }) do
        div(class: "time-scrubber__day-row") do
          button(
            type: "button",
            class: "time-scrubber__btn",
            data: { action: "time-scrubber#shiftDay", delta: "-1" },
            aria: { label: t("map.time_scrubber.prev_day") }
          ) { "‹" }
          label(class: "time-scrubber__date-pick") do
            span(class: "sr-only") { t("map.time_scrubber.date_aria") }
            input(
              type: "date",
              class: "time-scrubber__date-input",
              data: {
                time_scrubber_target: "dateInput",
                action: "change->time-scrubber#pickDate"
              },
              aria: { label: t("map.time_scrubber.date_aria") }
            )
          end
          button(
            type: "button",
            class: "time-scrubber__btn",
            data: { action: "time-scrubber#shiftDay", delta: "1" },
            aria: { label: t("map.time_scrubber.next_day") }
          ) { "›" }
          button(
            type: "button",
            class: "time-scrubber__btn time-scrubber__btn--primary",
            data: { action: "time-scrubber#jumpToNow" }
          ) { t("map.time_scrubber.now") }
          span(
            class: "time-scrubber__badge",
            data: { time_scrubber_target: "badge" }
          ) { t("map.time_scrubber.synthetic_badge") }
        end

        div(class: "time-scrubber__footer") do
          span(class: "time-scrubber__stats", data: { time_scrubber_target: "vehicleCount" }) { t("map.time_scrubber.vehicle_count", count: 0) }
        end
      end
    end
  end

  def render_map_icon
    svg(
      xmlns: "http://www.w3.org/2000/svg",
      viewbox: "0 0 24 24",
      fill: "none",
      stroke: "currentColor",
      stroke_width: "2",
      stroke_linecap: "round",
      stroke_linejoin: "round",
      class: "size-5 text-primary"
    ) do |s|
      s.path(d: "M14.106 5.553a2 2 0 0 0 1.788 0l3.659-1.83A1 1 0 0 1 21 4.619v12.764a1 1 0 0 1-.553.894l-4.553 2.277a2 2 0 0 1-1.788 0l-4.212-2.106a2 2 0 0 0-1.788 0l-3.659 1.83A1 1 0 0 1 3 19.381V6.618a1 1 0 0 1 .553-.894l4.553-2.277a2 2 0 0 1 1.788 0z")
      s.path(d: "M15 5.764v15")
      s.path(d: "M9 3.236v15")
    end
  end

  def render_theme_toggle
    button(
      type: "button",
      class: "theme-toggle inline-flex shrink-0 items-center rounded-lg border border-border bg-muted/50 p-0.5",
      aria: { label: t("map.theme_toggle") },
      data: {
        controller: "ruby-ui--theme-toggle",
        action: "click->ruby-ui--theme-toggle#toggle"
      }
    ) do
      span(
        class: "theme-toggle-button",
        aria: { hidden: true },
        data: { ruby_ui__theme_toggle_target: "lightButton" }
      ) { render_sun_icon }

      span(
        class: "theme-toggle-button hidden",
        aria: { hidden: true },
        data: { ruby_ui__theme_toggle_target: "darkButton" }
      ) { render_moon_icon }
    end
  end

  def render_sun_icon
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
      s.circle(cx: "12", cy: "12", r: "4")
      s.path(d: "M12 2v2")
      s.path(d: "M12 20v2")
      s.path(d: "m4.93 4.93 1.41 1.41")
      s.path(d: "m17.66 17.66 1.41 1.41")
      s.path(d: "M2 12h2")
      s.path(d: "M20 12h2")
      s.path(d: "m6.34 17.66-1.41 1.41")
      s.path(d: "m19.07 4.93-1.41 1.41")
    end
  end

  def render_moon_icon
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
      s.path(d: "M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z")
    end
  end
end
