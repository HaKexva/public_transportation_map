# frozen_string_literal: true

require "test_helper"

class ProblemReportsControllerTest < ActionDispatch::IntegrationTest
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

  test "lists problem reports" do
    ProblemReport.create!(
      category: "depot",
      route_label: "593",
      body: "場站應為淡水站"
    )

    get problem_reports_path, headers: {
      "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "secret")
    }
    assert_response :success
    assert_match "593", response.body
    assert_match "場站應為淡水站", response.body
  end
end
