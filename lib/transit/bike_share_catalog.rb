# frozen_string_literal: true

module Transit
  # Public bike-share service areas shown in the 公共單車 transport mode.
  # YouBike live docks come from the operator feed; Moovo (dockless) comes
  # from TDX Bike APIs (ServiceType=3). Historical brands (T-Bike, P-Bike,
  # iBike) map onto the current YouBike area codes so search still finds them.
  #
  # Order follows 北北基桃竹竹苗中彰投雲嘉嘉南高屏宜花東澎金馬
  # (only regions with a live YouBike or Moovo feed).
  module BikeShareCatalog
    # Approximate service-area boxes. Order: [min_lat, min_lng, max_lat, max_lng]
    REGIONS = [
      {
        id: "taipei",
        area_codes: %w[00],
        brand: "youbike",
        name: "YouBike 臺北市",
        name_en: "YouBike Taipei",
        aliases: %w[ubike youbike],
        bbox: [ 24.95, 121.45, 25.22, 121.67 ]
      },
      {
        id: "new_taipei",
        area_codes: %w[05],
        brand: "youbike",
        name: "YouBike 新北市",
        name_en: "YouBike New Taipei",
        aliases: %w[ubike youbike],
        bbox: [ 24.82, 121.28, 25.32, 121.95 ]
      },
      {
        id: "taoyuan",
        area_codes: %w[07],
        brand: "youbike",
        name: "YouBike 桃園市",
        name_en: "YouBike Taoyuan",
        aliases: %w[ubike youbike ibike],
        legacy: "iBike",
        bbox: [ 24.82, 120.98, 25.14, 121.48 ]
      },
      {
        id: "hsinchu_city",
        area_codes: %w[09],
        brand: "youbike",
        name: "YouBike 新竹市",
        name_en: "YouBike Hsinchu City",
        aliases: %w[ubike youbike],
        bbox: [ 24.72, 120.88, 24.88, 121.05 ]
      },
      {
        id: "hsinchu_county",
        area_codes: %w[0B],
        brand: "youbike",
        name: "YouBike 新竹縣",
        name_en: "YouBike Hsinchu County",
        aliases: %w[ubike youbike tbike t-bike],
        legacy: "T-Bike",
        bbox: [ 24.52, 120.88, 24.95, 121.35 ]
      },
      {
        id: "hsinchu_science_park",
        area_codes: %w[10],
        brand: "youbike",
        name: "YouBike 竹科",
        name_en: "YouBike Hsinchu Science Park",
        aliases: %w[ubike youbike],
        bbox: [ 24.75, 120.97, 24.82, 121.05 ]
      },
      {
        id: "miaoli",
        area_codes: %w[0A],
        brand: "youbike",
        name: "YouBike 苗栗縣",
        name_en: "YouBike Miaoli",
        aliases: %w[ubike youbike],
        bbox: [ 24.35, 120.55, 24.75, 121.05 ]
      },
      {
        id: "taichung",
        area_codes: %w[01],
        brand: "youbike",
        name: "YouBike 臺中市",
        name_en: "YouBike Taichung",
        aliases: %w[ubike youbike ibike],
        legacy: "iBike",
        bbox: [ 24.05, 120.45, 24.35, 120.85 ]
      },
      {
        id: "changhua",
        brand: "moovo",
        city_map: "Changhua",
        tdx_city: "ChanghuaCounty",
        name: "Moovo 彰化縣",
        name_en: "Moovo Changhua",
        aliases: %w[moovo 無樁],
        bbox: [ 23.78, 120.25, 24.18, 120.65 ]
      },
      {
        id: "yunlin",
        brand: "moovo",
        city_map: "Yunlin",
        tdx_city: "YunlinCounty",
        name: "Moovo 雲林縣",
        name_en: "Moovo Yunlin",
        aliases: %w[moovo 無樁],
        bbox: [ 23.50, 120.10, 23.85, 120.65 ]
      },
      {
        id: "chiayi_city",
        area_codes: %w[08],
        brand: "youbike",
        name: "YouBike 嘉義市",
        name_en: "YouBike Chiayi City",
        aliases: %w[ubike youbike],
        bbox: [ 23.44, 120.40, 23.52, 120.50 ]
      },
      {
        id: "chiayi_county",
        area_codes: %w[11],
        brand: "youbike",
        name: "YouBike 嘉義縣",
        name_en: "YouBike Chiayi County",
        aliases: %w[ubike youbike],
        bbox: [ 23.35, 120.20, 23.60, 120.55 ]
      },
      {
        id: "tainan",
        area_codes: %w[13],
        brand: "youbike",
        name: "YouBike 臺南市",
        name_en: "YouBike Tainan",
        aliases: %w[ubike youbike tbike t-bike],
        legacy: "T-Bike",
        bbox: [ 22.88, 120.05, 23.25, 120.45 ]
      },
      {
        id: "kaohsiung",
        area_codes: %w[12],
        brand: "youbike",
        name: "YouBike 高雄市",
        name_en: "YouBike Kaohsiung",
        aliases: %w[ubike youbike],
        bbox: [ 22.45, 120.15, 22.85, 120.45 ]
      },
      {
        id: "pingtung",
        area_codes: %w[14],
        brand: "youbike",
        name: "YouBike 屏東縣",
        name_en: "YouBike Pingtung",
        aliases: %w[ubike youbike pbike p-bike],
        legacy: "P-Bike",
        bbox: [ 22.35, 120.40, 22.75, 120.70 ]
      },
      {
        id: "hualien",
        brand: "moovo",
        city_map: "Hualien",
        tdx_city: "HualienCounty",
        name: "Moovo 花蓮縣",
        name_en: "Moovo Hualien",
        aliases: %w[moovo 無樁],
        bbox: [ 23.90, 121.50, 24.10, 121.65 ]
      },
      {
        id: "taitung",
        area_codes: %w[15],
        brand: "youbike",
        name: "YouBike 臺東縣",
        name_en: "YouBike Taitung",
        aliases: %w[ubike youbike],
        bbox: [ 22.65, 120.95, 22.90, 121.25 ]
      }
    ].freeze

    module_function

    def regions
      REGIONS
    end

    def discontinued
      []
    end

    def find(id)
      REGIONS.find { |region| region[:id].to_s == id.to_s }
    end

    def area_codes_for(ids)
      Array(ids).flat_map { |id| find(id)&.dig(:area_codes) || [] }.uniq
    end

    def region_for_area_code(code)
      REGIONS.find { |region| Array(region[:area_codes]).include?(code.to_s) }
    end

    def region_for_tdx_city(city)
      REGIONS.find { |region| region[:tdx_city].to_s == city.to_s }
    end

    def moovo_tdx_cities
      REGIONS.filter_map { |region| region[:tdx_city] if region[:brand].to_s == "moovo" }
    end

    def moovo_city_maps
      REGIONS.filter_map { |region| region[:city_map] if region[:brand].to_s == "moovo" }
    end

    def payload(locale: I18n.locale)
      english = locale.to_s.start_with?("en")
      {
        regions: REGIONS.map { |region| serialize_region(region, english:) },
        discontinued: []
      }
    end

    def serialize_region(region, english:)
      {
        id: region[:id],
        brand: region[:brand],
        name: english ? (region[:name_en] || region[:name]) : region[:name],
        name_en: region[:name_en],
        aliases: region[:aliases] || [],
        legacy: region[:legacy],
        area_codes: region[:area_codes] || [],
        city_map: region[:city_map],
        tdx_city: region[:tdx_city],
        bbox: region[:bbox],
        status: region[:status] || :active,
        note: english ? (region[:note_en] || region[:note]) : region[:note]
      }.compact
    end
  end
end
