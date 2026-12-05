# frozen_string_literal: true

module ProblemReportsHelper
  PREVIEW_WIDTH = 320
  PREVIEW_HEIGHT = 180
  PREVIEW_PADDING = 12

  # Inline SVG preview of the user's hand-drawn route (equirectangular fit).
  def drawn_path_svg(report)
    strokes = report.drawn_strokes
    return if strokes.blank?

    points = strokes.flatten(1)
    lngs = points.map(&:first)
    lats = points.map(&:second)
    mid_lat = (lats.min + lats.max) / 2.0
    x_scale = Math.cos(mid_lat * Math::PI / 180)
    span_x = [ (lngs.max - lngs.min) * x_scale, 1e-6 ].max
    span_y = [ lats.max - lats.min, 1e-6 ].max
    inner_w = PREVIEW_WIDTH - (PREVIEW_PADDING * 2)
    inner_h = PREVIEW_HEIGHT - (PREVIEW_PADDING * 2)
    scale = [ inner_w / span_x, inner_h / span_y ].min
    off_x = (PREVIEW_WIDTH - (span_x * scale)) / 2.0
    off_y = (PREVIEW_HEIGHT - (span_y * scale)) / 2.0

    polylines = strokes.map do |stroke|
      coords = stroke.map do |lng, lat|
        x = off_x + ((lng - lngs.min) * x_scale * scale)
        y = off_y + ((lats.max - lat) * scale)
        "#{x.round(1)},#{y.round(1)}"
      end
      tag.polyline(points: coords.join(" "), fill: "none", stroke: "#e11d48", "stroke-width": 3,
                   "stroke-linecap": "round", "stroke-linejoin": "round")
    end

    tag.svg(safe_join(polylines),
            viewBox: "0 0 #{PREVIEW_WIDTH} #{PREVIEW_HEIGHT}",
            class: "h-auto w-full max-w-xs rounded-md border border-border bg-muted/30",
            role: "img",
            "aria-label": t("problem_reports.drawn_label"))
  end
end
