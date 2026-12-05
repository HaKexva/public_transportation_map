# frozen_string_literal: true

module Api
  class ProblemReportsController < ApplicationController
    def create
      report = ProblemReport.new(report_params)
      report.locale = I18n.locale.to_s if report.locale.blank?
      report.status = "open"

      if report.save
        render json: { id: report.id, ok: true }, status: :created
      else
        render json: { errors: report.errors.full_messages }, status: :unprocessable_entity
      end
    end

    private

    def report_params
      params.require(:problem_report).permit(
        :category,
        :route_label,
        :route_id,
        :body,
        :page_url,
        :locale,
        :drawn_path
      )
    end
  end
end
