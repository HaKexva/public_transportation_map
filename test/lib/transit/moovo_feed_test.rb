# frozen_string_literal: true

require "test_helper"

class MoovoFeedTest < ActiveSupport::TestCase
  def sample_page(name: "烏溪堤岸", bikes: 3, lat: 24.11491, lng: 120.541422, town: "彰化")
    <<~HTML
      <div id="city_map_TAB_BUTTON_5"><div class="city_map_location_label">#{town} 1 站點</div></div>
      <div id="city_map_TAB_CONTENT_8">
        <div class="city-location-row-block">
          <div class="city-location-row">
            <div class="city-location-td clt-1c"><span>1</span></div>
            <div class="city-location-td clt-4c"><span>#{name}</span></div>
            <div class="city-location-td clt-1c"><span>#{bikes}</span></div>
            <div class="city-location-td clt-1c">
              <a class="Google_Maps_icon" data-lat="#{lat}" data-lon="#{lng}"></a>
            </div>
          </div>
        </div>
      </div>
    HTML
  end

  test "parses official city-map HTML into dockless stations" do
    pages = {
      "Changhua" => sample_page,
      "Yunlin" => sample_page(name: "斗六火車站前站", bikes: 5, lat: 23.711, lng: 120.543, town: "斗六"),
      "Hualien" => sample_page(name: "花蓮火車站", bikes: 2, lat: 23.992, lng: 121.601, town: "花蓮市")
    }
    cache = ActiveSupport::Cache::MemoryStore.new
    result = Transit::MoovoFeed.new(cache:, fetcher: ->(slug) { pages.fetch(slug) }).call

    refute result.stale?
    assert_equal 3, result.stations.length

    changhua = result.stations.find { |station| station[:region_id] == "changhua" }
    assert_equal "moovo", changhua[:brand]
    assert changhua[:dockless]
    assert_nil changhua[:docks]
    assert_equal "烏溪堤岸", changhua[:name]
    assert_equal "彰化", changhua[:district]
    assert_equal 3, changhua[:bikes]
    assert_equal({ yb2: 3, electric: 0 }, changhua[:bikes_by_type])
    assert_in_delta 24.11491, changhua[:lat]
    assert changhua[:open]
  end

  test "call serves cached stations without refetching" do
    calls = 0
    cache = ActiveSupport::Cache::MemoryStore.new
    cache.write(Transit::MoovoFeed::CACHE_KEY, [ { id: "moovo:x" } ], expires_in: 1.minute)

    result = Transit::MoovoFeed.new(cache:, fetcher: ->(_) { calls += 1; "" }).call

    assert_equal 0, calls
    assert_equal 1, result.stations.length
  end

  test "falls back to stale snapshot when every city map fails" do
    cache = ActiveSupport::Cache::MemoryStore.new
    Transit::MoovoFeed.new(
      cache:,
      fetcher: ->(slug) { sample_page(name: "cache-#{slug}") }
    ).call
    cache.delete(Transit::MoovoFeed::CACHE_KEY)
    cache.delete(Transit::MoovoFeed::FAILED_KEY)

    result = Transit::MoovoFeed.new(cache:, fetcher: ->(_) { raise Transit::MoovoFeed::Error, "boom" }).call

    assert result.stale?
    assert_match(/boom/, result.error.to_s)
    assert_operator result.stations.length, :>=, 1
  end
end
