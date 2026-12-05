# frozen_string_literal: true

require "test_helper"

class ProblemReportsExportTest < ActionDispatch::IntegrationTest
  setup do
    @previous_user = ENV["ADMIN_USERNAME"]
    @previous_pass = ENV["ADMIN_PASSWORD"]
    ENV["ADMIN_USERNAME"] = "admin"
    ENV["ADMIN_PASSWORD"] = "secret"
  end

  teardown do
    ENV["ADMIN_USERNAME"] = @previous_user
    ENV["ADMIN_PASSWORD"] = @previous_pass
  end

  test "export returns all reports as markdown" do
    report = ProblemReport.create!(category: "geometry", route_label: "紅22", body: "畫偏了")

    get export_problem_reports_path, headers: { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "secret") }

    assert_response :success
    assert_match %r{\Atext/markdown}, response.media_type
    assert_includes response.body, "## ##{report.id}"
    assert_includes response.body, "畫偏了"
    assert_includes response.body, "紅22"
  end

  test "admin index shows a preview of the hand-drawn route" do
    ProblemReport.create!(
      body: "畫偏了",
      drawn_path: { type: "LineString", coordinates: [ [ 121.5, 25.0 ], [ 121.51, 25.01 ] ] }.to_json
    )

    get problem_reports_path, headers: { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "secret") }

    assert_response :success
    assert_select "svg polyline"
  end
end
