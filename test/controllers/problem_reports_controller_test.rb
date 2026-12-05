# frozen_string_literal: true

require "test_helper"

class ProblemReportsControllerTest < ActionDispatch::IntegrationTest
  test "lists problem reports" do
    ProblemReport.create!(
      category: "depot",
      route_label: "593",
      body: "場站應為淡水站"
    )

    get problem_reports_path
    assert_response :success
    assert_match "593", response.body
    assert_match "場站應為淡水站", response.body
  end
end
