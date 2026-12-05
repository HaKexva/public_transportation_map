# frozen_string_literal: true

require "test_helper"

class DashboardsProblemReportDrawTest < ActionDispatch::IntegrationTest
  test "problem report dialog offers drawing the correct route on the map" do
    get root_path

    assert_response :success
    # Dialog content lives inside a <template>; assert against the raw HTML.
    assert_includes response.body, "problem-report#startDraw"
    assert_includes response.body, "problem-report#clearDraw"
    assert_includes response.body, "在地圖上畫出正確路線"
  end
end
