# frozen_string_literal: true

require "test_helper"

class TransitTownLookupTest < ActiveSupport::TestCase
  test "splits Chiayi City into 東區 and 西區" do
    assert_equal "嘉義市西區", Transit::TownLookup.label(23.4793, 120.4411) # 嘉義火車站
    assert_equal "嘉義市東區", Transit::TownLookup.label(23.4806, 120.4506) # 文化路夜市
  end

  test "resolves districts in other cities" do
    assert_equal "臺北市大安區", Transit::TownLookup.label(25.0300, 121.5357)
    assert_equal "桃園市桃園區", Transit::TownLookup.label(24.9892, 121.3146)
  end

  test "returns nil far from land" do
    assert_nil Transit::TownLookup.find(25.5, 122.2)
    assert_nil Transit::TownLookup.find(nil, nil)
  end
end
