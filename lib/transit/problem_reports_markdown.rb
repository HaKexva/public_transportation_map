# frozen_string_literal: true

module Transit
  # Single Markdown dump of every problem report so the backend can read them
  # as one file (docs/problem_reports.md) instead of only the HTML admin list.
  # The DB stays the source of truth; this file is regenerated on each
  # create/update and on demand (export action / rake task).
  class ProblemReportsMarkdown
    class << self
      def file_path
        @file_path ||=
          Pathname.new(ENV.fetch("PROBLEM_REPORTS_MARKDOWN_PATH",
                                 Rails.root.join("docs/problem_reports.md").to_s))
      end

      attr_writer :file_path

      def build(reports)
        reports = Array(reports)
        lines = [
          "# #{I18n.t("problem_reports.title")}",
          "",
          "> #{I18n.t("problem_reports.markdown_note", count: reports.size)}",
          ""
        ]

        if reports.empty?
          lines << I18n.t("problem_reports.empty")
          lines << ""
          return lines.join("\n")
        end

        reports.each do |report|
          lines << report_markdown(report)
        end

        lines.join("\n")
      end

      def export!(path: file_path)
        content = build(ProblemReport.newest_first.to_a)
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, content)
        content
      end

      # Best-effort file sync after DB writes; never breaks the report flow.
      # Skip in tests (already covered by explicit export calls) unless forced.
      def auto_export!
        return if Rails.env.test? && ENV["PROBLEM_REPORTS_MARKDOWN_EXPORT_IN_TESTS"] != "1"

        export!
      rescue StandardError => e
        Rails.logger&.warn("[ProblemReportsMarkdown] export failed: #{e.class}: #{e.message}")
        nil
      end

      private

      def report_markdown(report)
        status = I18n.t("problem_reports.statuses.#{report.status}", default: report.status)
        meta = [
          "#{I18n.t("problem_reports.markdown_status")}: #{status}",
          "#{I18n.t("problem_reports.category_label")}: #{report.category.present? ? "#{I18n.t("problem_reports.categories.#{report.category}", default: report.category)} (#{report.category})" : "-"}",
          "#{I18n.t("problem_reports.markdown_route")}: #{report.route_label.present? ? report.route_label : "-"}#{report.route_id.present? ? " (`#{report.route_id}`)" : ""}"
        ]
        if report.drawn_geometry
          meta << I18n.t("problem_reports.markdown_drawn",
                         strokes: report.drawn_strokes.size,
                         points: report.drawn_point_count)
        end

        lines = [
          "## ##{report.id} · #{report.created_at&.in_time_zone&.strftime("%Y-%m-%d %H:%M")} · #{status}",
          "",
          meta.map { |row| "- #{row}" }.join("\n"),
          "",
          report.body.to_s,
          ""
        ]

        if report.drawn_geometry
          lines << "```geojson"
          lines << JSON.generate(report.drawn_geometry)
          lines << "```"
          lines << ""
        end

        if report.admin_response.present?
          responded_at = report.responded_at&.in_time_zone&.strftime("%Y-%m-%d %H:%M")
          lines << "**#{I18n.t("problem_reports.response_label")}**#{" (#{responded_at})" if responded_at}: #{report.admin_response}"
          lines << ""
        end

        lines.join("\n")
      end
    end
  end
end
