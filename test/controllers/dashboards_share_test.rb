# frozen_string_literal: true

require "test_helper"

class DashboardsShareTest < ActionDispatch::IntegrationTest
  test "share dialog template is rendered in the dashboard" do
    get root_path

    assert_response :success
    assert_select "#map-share-dialog-root"
    assert_select "#map-share"
    assert_select "#map-share-url[readonly]"
    assert_select "#map-share-copy"
    assert_select "[data-share-status]"
  end
end
