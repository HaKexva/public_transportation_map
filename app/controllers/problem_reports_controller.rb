# frozen_string_literal: true

class ProblemReportsController < ApplicationController
  include AdminAuthenticatable

  def index
    @reports = ProblemReport.open_first.limit(200)
  end

  def export
    content = Transit::ProblemReportsMarkdown.export!
    send_data content,
      filename: "problem_reports.md",
      type: "text/markdown; charset=utf-8",
      disposition: "inline"
  end

  def update
    report = ProblemReport.find(params[:id])
    if report.update(admin_params)
      redirect_to problem_reports_path(anchor: "report-#{report.id}"), notice: t("problem_reports.updated")
    else
      redirect_to problem_reports_path(anchor: "report-#{report.id}"), alert: report.errors.full_messages.to_sentence
    end
  end

  private

  def admin_params
    params.require(:problem_report).permit(:admin_response, :status)
  end
end
