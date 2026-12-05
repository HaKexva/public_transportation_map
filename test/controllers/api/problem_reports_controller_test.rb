# frozen_string_literal: true

require "test_helper"

class Api::ProblemReportsControllerTest < ActionDispatch::IntegrationTest
  test "creates a problem report" do
    assert_difference -> { ProblemReport.count }, 1 do
      post api_problem_reports_path, params: {
        problem_report: {
          category: "geometry",
          route_label: "紅22",
          route_id: "new_taipei_r22",
          body: "這段畫偏了，應該貼海岸線。",
          page_url: "http://www.example.com/bus"
        }
      }, as: :json
    end

    assert_response :created
    report = ProblemReport.order(:id).last
    assert_equal "geometry", report.category
    assert_equal "紅22", report.route_label
    assert_equal report.id, response.parsed_body["id"]
  end

  test "stores a hand-drawn route" do
    path = { type: "MultiLineString", coordinates: [ [ [ 121.5, 25.0 ], [ 121.51, 25.01 ] ], [ [ 121.52, 25.02 ], [ 121.53, 25.03 ] ] ] }.to_json

    post api_problem_reports_path, params: {
      problem_report: { body: "畫偏了", drawn_path: path }
    }, as: :json

    assert_response :created
    report = ProblemReport.order(:id).last
    assert_equal 2, report.drawn_strokes.size
    assert_equal 4, report.drawn_point_count
  end

  test "rejects an invalid hand-drawn route" do
    assert_no_difference -> { ProblemReport.count } do
      post api_problem_reports_path, params: {
        problem_report: { body: "畫偏了", drawn_path: { type: "Point", coordinates: [ 1, 2 ] }.to_json }
      }, as: :json
    end

    assert_response :unprocessable_entity

    assert_no_difference -> { ProblemReport.count } do
      post api_problem_reports_path, params: {
        problem_report: { body: "畫偏了", drawn_path: { type: "LineString", coordinates: [ [ 999, 25 ], [ 1, 2 ] ] }.to_json }
      }, as: :json
    end

    assert_response :unprocessable_entity
  end

  test "rejects blank body" do
    assert_no_difference -> { ProblemReport.count } do
      post api_problem_reports_path, params: {
        problem_report: { body: "" }
      }, as: :json
    end

    assert_response :unprocessable_entity
  end
end
