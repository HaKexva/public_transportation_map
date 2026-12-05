# frozen_string_literal: true

require "test_helper"

class BikeShareCatalogTest < ActiveSupport::TestCase
  test "maps legacy brands onto youbike service areas" do
    pingtung = Transit::BikeShareCatalog.find("pingtung")
    hsinchu = Transit::BikeShareCatalog.find("hsinchu_county")
    tainan = Transit::BikeShareCatalog.find("tainan")

    assert_equal "P-Bike", pingtung[:legacy]
    assert_includes pingtung[:aliases], "pbike"
    assert_equal %w[14], pingtung[:area_codes]

    assert_equal "T-Bike", hsinchu[:legacy]
    assert_includes hsinchu[:aliases], "tbike"
    assert_equal "T-Bike", tainan[:legacy]
  end

  test "orders regions north-to-south like bus cities" do
    ids = Transit::BikeShareCatalog.regions.map { |region| region[:id] }
    assert_equal %w[taipei new_taipei taoyuan], ids.take(3)
    assert_operator ids.index("hsinchu_city"), :<, ids.index("hsinchu_county")
    assert_operator ids.index("taichung"), :<, ids.index("changhua")
    assert_operator ids.index("changhua"), :<, ids.index("yunlin")
    assert_operator ids.index("yunlin"), :<, ids.index("chiayi_city")
    assert_operator ids.index("kaohsiung"), :<, ids.index("pingtung")
    assert_operator ids.index("hualien"), :<, ids.index("taitung")
    assert_equal "taitung", ids.last
  end

  test "includes Moovo service areas from official city maps" do
    assert_equal %w[Changhua Yunlin Hualien], Transit::BikeShareCatalog.moovo_city_maps
    assert_equal "moovo", Transit::BikeShareCatalog.find("yunlin")[:brand]
    assert_equal "Changhua", Transit::BikeShareCatalog.find("changhua")[:city_map]
    assert_equal "yunlin", Transit::BikeShareCatalog.region_for_tdx_city("YunlinCounty")[:id]
  end

  test "does not list discontinued dockless systems" do
    assert_nil Transit::BikeShareCatalog.find("obike")
    assert_empty Transit::BikeShareCatalog.discontinued
    assert_empty Transit::BikeShareCatalog.payload(locale: :en)[:discontinued]
  end

  test "payload exposes regions for the bike mode sidebar" do
    payload = Transit::BikeShareCatalog.payload(locale: :en)
    assert_operator payload[:regions].length, :>=, 10
    assert payload[:regions].any? { |region| region[:id] == "pingtung" && region[:legacy] == "P-Bike" }
  end

  test "area_codes_for resolves region ids" do
    assert_equal %w[00 14], Transit::BikeShareCatalog.area_codes_for(%w[taipei pingtung])
  end
end
