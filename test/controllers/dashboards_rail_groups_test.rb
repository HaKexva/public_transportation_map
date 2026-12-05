# frozen_string_literal: true

require "test_helper"

class DashboardsRailGroupsTest < ActionDispatch::IntegrationTest
  test "danhai group collapsible header has chevron and thumbnail" do
    get root_path
    assert_response :success
    # Collapsible group with trigger + chevron + thumbnail + label
    assert_select ".route-search-group[data-controller~='ruby-ui--collapsible']" do
      assert_select ".bus-fold__trigger" do
        assert_select ".bus-fold__chevron", minimum: 1
        assert_select ".rail-group-thumb" do
          assert_select ".map-legend-parallel-lines", minimum: 1
        end
        assert_select "span", text: /淡海輕軌/
      end
      assert_select ".route-search-item", minimum: 2
    end
  end
end
