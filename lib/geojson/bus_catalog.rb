# frozen_string_literal: true

require "digest"

module Geojson
  module BusCatalog
    City = Data.define(:id, :tdx_city, :kind)

    # TDX city codes for /v2/Bus/*/City/{City}. Intercity (公路客運) uses
    # /v2/Bus/*/InterCity instead of a city path.
    # Order: 北北基桃竹竹苗中彰投雲嘉嘉南高屏宜花東澎金馬 (+ 公路客運).
    CITIES = [
      City.new(id: "Taipei", tdx_city: "Taipei", kind: :city),
      City.new(id: "NewTaipei", tdx_city: "NewTaipei", kind: :city),
      City.new(id: "Keelung", tdx_city: "Keelung", kind: :city),
      City.new(id: "Taoyuan", tdx_city: "Taoyuan", kind: :city),
      City.new(id: "Hsinchu", tdx_city: "Hsinchu", kind: :city),
      City.new(id: "HsinchuCounty", tdx_city: "HsinchuCounty", kind: :city),
      City.new(id: "MiaoliCounty", tdx_city: "MiaoliCounty", kind: :city),
      City.new(id: "Taichung", tdx_city: "Taichung", kind: :city),
      City.new(id: "ChanghuaCounty", tdx_city: "ChanghuaCounty", kind: :city),
      City.new(id: "NantouCounty", tdx_city: "NantouCounty", kind: :city),
      City.new(id: "YunlinCounty", tdx_city: "YunlinCounty", kind: :city),
      City.new(id: "Chiayi", tdx_city: "Chiayi", kind: :city),
      City.new(id: "ChiayiCounty", tdx_city: "ChiayiCounty", kind: :city),
      City.new(id: "Tainan", tdx_city: "Tainan", kind: :city),
      City.new(id: "Kaohsiung", tdx_city: "Kaohsiung", kind: :city),
      City.new(id: "PingtungCounty", tdx_city: "PingtungCounty", kind: :city),
      City.new(id: "YilanCounty", tdx_city: "YilanCounty", kind: :city),
      City.new(id: "HualienCounty", tdx_city: "HualienCounty", kind: :city),
      City.new(id: "TaitungCounty", tdx_city: "TaitungCounty", kind: :city),
      City.new(id: "PenghuCounty", tdx_city: "PenghuCounty", kind: :city),
      City.new(id: "KinmenCounty", tdx_city: "KinmenCounty", kind: :city),
      # LienchiangCounty (馬祖) omitted: no usable official route maps;
      # TDX shapes are also sparse/unusable on the map.
      City.new(id: "InterCity", tdx_city: nil, kind: :intercity)
    ].freeze

    GREATER_TAIPEI_CITY_IDS = %w[Taipei NewTaipei].freeze
    OTHER_BAND = :other

    # Taoyuan Metro feeders. The city's 紅線／綠線／黃線 are ordinary named routes.
    # Published refs are BR, GR, and GR2; GR1 is accepted for the same green feeder.
    TAOYUAN_METRO_FEEDER = /\A(?:BR|GR\d*)\z/
    TAOYUAN_LOOP = /\A(?:NL|SL)\z/
    TAOYUAN_COLOR_LINE = /\A[紅綠黃]線\z/
    # Numbered 1–100 are trunk buses. Suffixes inherit the base name; 13A is a
    # separate route (南竹－開南大學) and does not carry 龍壽南竹幹線.
    TAOYUAN_TRUNK_NAMES = {
      "1" => "台一幹線",
      "11" => "中山長興幹線",
      "12" => "大湳長庚幹線",
      "13" => "龍壽南竹幹線",
      "15" => "中園大竹幹線",
      "16" => "大龍竹幹線"
    }.freeze

    # Named New Taipei community buses that sit with F（新北市新巴士）but lack an F code.
    F_SERIES_NAMED = %w[
      吉林線
      直潭里線
      貢寮區學生專車
      塗潭平日線
      塗潭假日線
      福連線
      龍崗線
    ].freeze

    # 新北市跨區幹線公車 (and published variants: 區 / 綠野香坡 / 海科館 / 直達…).
    # Dual-listed under 一般公車 → 新北市幹線公車; primary band stays hundreds / color.
    NEW_TAIPEI_TRUNK_BASES = %w[
      57 99 264 624 637 656 667 704 705 706 788 791 795
      813 819 849 857 860 862 880 923 936 981 982
      橘5 藍15 紅22 藍22 藍38
    ].freeze

    # Taipei metro-bus (幹線) former route numbers — shown as （原XXX路）in the sidebar.
    TAIPEI_TRUNK_FORMER = {
      "敦化幹線" => "285",
      "復興幹線" => "74",
      "承德幹線" => "266",
      "中山幹線" => "220",
      "重慶幹線" => "601",
      "松江新生幹線" => "642",
      "內湖幹線" => "287",
      "羅斯福路幹線" => "236",
      "基隆路幹線" => "650",
      "北環幹線" => "620",
      "東環幹線" => "綠16",
      "南環幹線" => "綠1",
      "仁愛幹線" => "263",
      "民生幹線" => "518",
      "和平幹線" => "15",
      "忠孝幹線" => "232副",
      "信義幹線" => "588",
      "南京幹線" => "棕9",
      "民權幹線" => "紅32"
    }.freeze
    TAOYUAN_TRUNK_NAME_EXCEPTIONS = %w[13A].freeze
    # 501–506 only. 5010 and the rest of the 5xxx coaches stay in 1000+.
    TAOYUAN_TOURIST = /\A50[1-6](?!\d)/

    # Color-coded MRT feeder routes (捷運接駁五色 / 高雄等彩線).
    COLOR_PREFIX_BANDS = {
      "紅" => :color_hong,
      "藍" => :color_lan,
      "綠" => :color_lu,
      "棕" => :color_zong,
      "橘" => :color_ju,
      "黃" => :color_huang
    }.freeze

    # Thematic bands after pure numeric hundreds (0–99, 100–199, …).
    SPECIAL_BAND_ORDER = [
      :keelung_tr,
      :taoyuan_trunk,
      :taoyuan_tourist,
      :metro_feeder,
      :loop_line,
      :taoyuan_free,
      :taoyuan_xingfu,
      # BR → R → G → O → BL → LB (metro line codes), then remaining feeders.
      :color_zong,
      :color_hong,
      :color_lu,
      :color_ju,
      :color_lan,
      :sanying,
      :color_huang,
      :s,
      :k,
      :pilot,
      :f_series,
      :nh,
      :taipei_tourist, # includes 活動專車 (event shuttles)
      :nk,
      :commuter,
      :trunk,
      :new_taipei_trunk,
      :civic_minibus,
      :maokong,
      :beishi,
      :huaien,
      :named_line,
      :express,
      :leapfrog,
      OTHER_BAND
    ].freeze

    # Parent folds: 一般公車 / 捷運、輕軌公車 / 小公車・F・市民小巴 / 專車.
    # Taipei and New Taipei feeders (including 新北捷運 黃線/環狀, 三鶯, 安坑)
    # are direct children of metro_bus — no separate Taipei / New Taipei split.
    BAND_SECTION_ORDER = %i[regular metro_bus minibus specialty].freeze
    METRO_BUS_ALL_BANDS = %i[
      color_zong color_hong color_lu color_ju color_lan sanying color_huang k pilot
    ].freeze
    MINIBUS_SECTION_BANDS = %i[s f_series civic_minibus].freeze
    SPECIALTY_SECTION_BANDS = %i[commuter nh nk].freeze
    NESTED_SECTIONS = {}.freeze
    SECTION_BANDS = {
      metro_bus: METRO_BUS_ALL_BANDS,
      minibus: MINIBUS_SECTION_BANDS,
      specialty: SPECIALTY_SECTION_BANDS
    }.freeze

    module_function

    def cities
      CITIES
    end

    def find(id)
      CITIES.find { |city| city.id == id.to_s }
    end

    def greater_taipei_city?(city_id)
      GREATER_TAIPEI_CITY_IDS.include?(city_id.to_s)
    end

    def sidebar_cities
      CITIES.reject { |city| greater_taipei_city?(city.id) }
    end

    def operators_by_city(routes)
      grouped = Hash.new { |hash, key| hash[key] = {} }

      Array(routes).each do |route|
        city_id = route["city_id"].to_s
        next if city_id.empty?

        [
          [ route["operator_id"], route["operator"], route["operator_en"] ],
          [ route["operator_id_2"], route["operator_2"], route["operator_2_en"] ]
        ].each do |operator_id, name, name_en|
          operator_id = operator_id.to_s
          next if operator_id.empty?

          grouped[city_id][operator_id] ||= {
            "id" => operator_id,
            "name" => name.to_s.presence || operator_id,
            "name_en" => name_en.to_s.presence
          }
        end
      end

      grouped.transform_values do |operators|
        operators.values.sort_by { |operator| operator["name"].to_s }
      end
    end

    # Only highway coaches fold by operator; every city bus uses route-number / theme bands.
    def fold_by_operator?(city_id, _routes = nil)
      find(city_id)&.kind == :intercity
    end

    def routes_for(routes, city_id: nil, city_ids: nil, operator_id: nil, operator_ids: nil)
      city_allow = Array(city_ids.presence || city_id).map(&:to_s)
      operator_allow = Array(operator_ids.presence || operator_id).map(&:to_s).reject(&:blank?)

      Array(routes).select do |route|
        next false if city_allow.any? && !city_allow.include?(route["city_id"].to_s)
        next true if operator_allow.empty?

        operator_allow.include?(route["operator_id"].to_s) || operator_allow.include?(route["operator_id_2"].to_s)
      end
    end

    def greater_taipei_routes(routes)
      routes_for(routes, city_ids: GREATER_TAIPEI_CITY_IDS)
    end

    def fold_by_hundreds?(city_id)
      return true if city_id.to_s == "GreaterTaipei"

      find(city_id)&.kind == :city
    end

    def route_number(ref)
      ref.to_s[/\d+/]&.to_i
    end

    def hundreds_band(ref)
      number = route_number(ref)
      return nil if number.nil?
      # 1717 / 5014 stay in 1000+ — do not truncate to 171 → 100–199.
      return 1000 if number >= 1000

      (number / 100) * 100
    end

    # Sidebar band for a public route ref: integer hundreds, or a thematic Symbol.
    def browse_band(ref, city_id: nil)
      text = ref.to_s.strip
      return OTHER_BAND if text.empty?

      # Keelung tourist / shuttle letters sit in the old 0–99 bucket as “T, R”.
      if city_id.to_s == "Keelung" && text.match?(/\A[RT]/i)
        return :keelung_tr
      end

      if city_id.to_s == "Taoyuan" && text.match?(TAOYUAN_METRO_FEEDER)
        return :metro_feeder
      end

      return :loop_line if city_id.to_s == "Taoyuan" && text.match?(TAOYUAN_LOOP)

      # Before color prefixes so 藍海2線先導公車 is not folded into 藍線接駁.
      return :pilot if text.include?("先導")

      unless city_id.to_s == "Taoyuan" && text.match?(TAOYUAN_COLOR_LINE)
        COLOR_PREFIX_BANDS.each do |prefix, band|
          return band if text.start_with?(prefix)
        end
      end

      return :s if text.match?(/\A小\d/)
      return :k if text.start_with?("安坑")
      return :sanying if text.start_with?("三鶯")
      # F652…, 幸福巴士F652延伸線, and named New Taipei community buses without an F code.
      return :f_series if text.match?(/(?<![A-Za-z])F\d/i) || f_series_named?(text)
      return :nk if text.include?("南軟")
      return :nh if text.include?("內科快線") || text.include?("內科通勤") || text.include?("雙園巴士")
      return :taipei_tourist if tourist_name_route?(text)
      # 通勤11… stay here; 606通勤 / 907通勤 stay in 6xx/9xx as primary and dual-list.
      return :commuter if text.include?("通勤") && !commuter_numbered_route?(text)
      return :civic_minibus if text.include?("市民小巴")
      return :trunk if text.include?("幹線")
      return :taoyuan_trunk if city_id.to_s == "Taoyuan" && taoyuan_trunk_route?(text)
      return :taoyuan_tourist if city_id.to_s == "Taoyuan" && text.match?(TAOYUAN_TOURIST)
      return :taoyuan_free if city_id.to_s == "Taoyuan" && text.match?(/\AL/i)
      return :taoyuan_xingfu if city_id.to_s == "Taoyuan" && text.match?(/\AT/i)
      return OTHER_BAND if text.include?("貓空")
      # 北士科1 and its BS1 alias share 其他 with the other odds and ends.
      return OTHER_BAND if text.start_with?("北士科") || text.match?(/\ABS1\z/i)
      return OTHER_BAND if text.include?("懷恩")
      return OTHER_BAND if text.start_with?("兒樂")
      return OTHER_BAND if text.include?("安芯")
      return OTHER_BAND if text.start_with?("新北市政府-三重")
      # 活動專車 shares the 觀光巴士、活動專車 fold with sightseeing buses.
      return :taipei_tourist if event_name_route?(text)
      # 景美-榮總(快) etc. — before OD leapfrog so the dash does not swallow them.
      return :express if express_name_route?(text)
      return :leapfrog if text.include?("跳蛙") && !leapfrog_numbered_route?(text)
      # Pure-text OD (三重-內科 / 湯泉-十四張-大坪林 / 淡水-國道1號-南港車站) → 跳蛙公車.
      return :leapfrog if od_place_label?(text)
      # Named “xx線” (大樹線…); numbered expresses with a trailing 線 (982直達新埔線)
      # stay with their hundreds band, not 地區線.
      stripped = text.sub(/（[^）]*）|\([^)]*\)\z/, "")
      return :named_line if stripped.match?(/線\z/) && !stripped.match?(/\A\d/)
      return OTHER_BAND if route_number(text).nil?

      hundreds_band(text)
    end

    def f_series_named?(ref)
      text = ref.to_s.sub(/（[^）]*）|\([^)]*\)\z/, "").strip
      F_SERIES_NAMED.include?(text)
    end

    def tourist_name_route?(ref)
      ref.to_s.match?(/臺?北觀光巴士/)
    end

    def tourist_numbered_route?(ref)
      text = ref.to_s.strip
      text.match?(/\A115(?:平日)?\z/) || text.match?(/\A177/) || text.include?("瑞芳觀光")
    end

    def event_name_route?(ref)
      ref.to_s.start_with?("新九號停車場")
    end

    def event_numbered_route?(ref)
      ref.to_s.include?("花季專車")
    end

    def leapfrog_numbered_route?(ref)
      ref.to_s.match?(/\A\d+.*跳蛙/)
    end

    # 景美-榮總(快) — named OD with （快）/ (快); not 內科快線.
    def express_name_route?(ref)
      text = ref.to_s.strip
      return false if text.include?("內科快線")
      return true if text.match?(/[（(]快[)）]/)

      text.include?("快") && od_place_label?(text)
    end

    # 232快 / 605快 — primary stays 2xx/6xx; dual-listed under 快速公車.
    def express_numbered_route?(ref)
      text = ref.to_s.strip
      return false if text.include?("內科")

      text.match?(/\A\d+.*快/)
    end

    # 606通勤 / 907通勤 — primary stays 6xx/9xx; dual-listed under 通勤公車.
    def commuter_numbered_route?(ref)
      ref.to_s.match?(/\A\d+.*通勤/)
    end

    # Most refs have one band; numbered tourist / event / 跳蛙 / 通勤 / 快 routes are dual-listed.
    def browse_bands(ref, city_id: nil)
      primary = browse_band(ref, city_id:)
      bands = [ primary ]
      bands << :taipei_tourist if tourist_numbered_route?(ref) && primary != :taipei_tourist
      bands << :taipei_tourist if event_numbered_route?(ref) && primary != :taipei_tourist
      bands << :express if express_numbered_route?(ref) && primary != :express
      bands << :leapfrog if leapfrog_numbered_route?(ref) && primary != :leapfrog
      bands << :commuter if commuter_numbered_route?(ref) && primary != :commuter
      if new_taipei_trunk_route?(ref, city_id:) && primary != :new_taipei_trunk
        bands << :new_taipei_trunk
      end
      bands
    end

    # 57 / 624綠野香坡 / 791繞貢寮 / 橘5… — New Taipei cross-district trunk set.
    def new_taipei_trunk_route?(ref, city_id: nil)
      if city_id.present? && !%w[NewTaipei Taipei].include?(city_id.to_s)
        return false
      end

      text = ref.to_s.sub(/（[^）]*）|\([^)]*\)\z/, "").strip
      return false if text.empty?

      NEW_TAIPEI_TRUNK_BASES.any? do |base|
        text == base || text.match?(/\A#{Regexp.escape(base)}(?!\d)/)
      end
    end

    def taoyuan_trunk_route?(ref)
      number = ref.to_s[/\A(\d+)/, 1]&.to_i
      number&.between?(1, 100) || false
    end

    # Trunk name for a Taoyuan 1–100 ref, or nil when the route has none.
    def taoyuan_trunk_name(ref)
      text = ref.to_s.strip
      return nil if text.empty? || TAOYUAN_TRUNK_NAME_EXCEPTIONS.include?(text)

      named = TAOYUAN_TRUNK_NAMES[text]
      return named if named

      base = text[/\A\d+/]
      return nil if base.blank? || base == text

      TAOYUAN_TRUNK_NAMES[base]
    end

    def taoyuan_trunk_names_payload
      { "names" => TAOYUAN_TRUNK_NAMES, "exceptions" => TAOYUAN_TRUNK_NAME_EXCEPTIONS }
    end

    def taipei_trunk_former(ref)
      text = ref.to_s.sub(/（[^）]*）|\([^)]*\)\z/, "").strip
      TAIPEI_TRUNK_FORMER[text]
    end

    # Sidebar note: 原266路 / 原232副 / 原綠16 (ATIS-style).
    def taipei_trunk_former_note(ref)
      former = taipei_trunk_former(ref)
      return nil if former.blank?

      former.match?(/\A\d+\z/) ? "原#{former}路" : "原#{former}"
    end

    def taipei_trunk_former_payload
      { "former" => TAIPEI_TRUNK_FORMER }
    end

    # Pure-text place OD: XXXX-XXXX(-XXXX). Numbered/letter-coded refs keep their bands
    # (716(台灣好行-…), F123-0640).
    def od_place_label?(ref)
      text = ref.to_s.strip
      return false unless text.match?(/[-－—]/)
      return false if text.match?(/\A[\dA-Za-z]/)

      true
    end

    def hundreds_band_label(band)
      return nil unless band.is_a?(Integer)
      return "0-99" if band.zero?
      return "1000+" if band >= 1000

      "#{band}-#{band + 99}"
    end

    # On-disk folder names must stay ASCII (git, URLs, shells). Labels stay in i18n.
    SPECIAL_BAND_DIRS = {
      keelung_tr: "r-t",
      taoyuan_trunk: "taoyuan-trunk",
      taoyuan_tourist: "taoyuan-tourist",
      taoyuan_free: "taoyuan-free",
      taoyuan_xingfu: "taoyuan-xingfu",
      metro_feeder: "metro-feeder",
      loop_line: "loop",
      color_hong: "r",
      color_lan: "bl",
      color_lu: "g",
      color_zong: "br",
      color_ju: "o",
      color_huang: "huang",
      s: "s",
      k: "k",
      sanying: "sanying",
      pilot: "pilot",
      f_series: "f",
      nh: "nh",
      taipei_tourist: "taipei-tourist",
      event: "event",
      nk: "nk",
      commuter: "commuter",
      trunk: "trunk",
      new_taipei_trunk: "new-taipei-trunk",
      express: "express",
      civic_minibus: "civic-minibus",
      maokong: "maokong",
      beishi: "beishi",
      huaien: "huaien",
      named_line: "named",
      leapfrog: "leapfrog",
      OTHER_BAND => "other"
    }.freeze

    # Pre-ASCII / pre-metro-code folder names still found in older checkouts.
    LEGACY_BAND_DIRS = {
      "R, T" => "r-t",
      "紅" => "r",
      "藍" => "bl",
      "綠" => "g",
      "棕" => "br",
      "橘" => "o",
      "r" => "r",
      "bl" => "bl",
      "g" => "g",
      "br" => "br",
      "o" => "o",
      "黃" => "huang",
      "小" => "s",
      "xiao" => "s",
      "安坑" => "k",
      "ankeng" => "k",
      "三鶯" => "sanying",
      "先導" => "pilot",
      "先導公車" => "pilot",
      "F" => "f",
      "內科通勤" => "nh",
      "內科快線" => "nh",
      "內科" => "nh",
      "neike" => "nh",
      "neike-commuter" => "nh-commuter",
      "neike-express" => "nh-express",
      "nh-commuter" => "nh-commuter",
      "nh-express" => "nh-express",
      "臺北觀光巴士" => "taipei-tourist",
      "台北觀光巴士" => "taipei-tourist",
      "南軟" => "nk",
      "nangang-soft" => "nk",
      "nangang_soft" => "nk",
      "nanruan" => "nk",
      "通勤" => "commuter",
      "幹線" => "trunk",
      "市民小巴" => "civic-minibus",
      "貓空" => "maokong",
      "北士科" => "beishi",
      "懷恩專車" => "huaien",
      "路線" => "named",
      "跳蛙" => "leapfrog",
      "跳蛙公車" => "leapfrog"
    }.freeze

    def browse_band_dir(ref, city_id: nil)
      band = browse_band(ref, city_id:)
      case band
      when Integer
        hundreds_band_label(band)
      when Symbol
        SPECIAL_BAND_DIRS[band] || band.to_s
      else
        "other"
      end
    end

    def browse_band_key(band)
      case band
      when Integer then band.to_s
      when Symbol then band.to_s
      else OTHER_BAND.to_s
      end
    end

    def parse_browse_band_key(value)
      text = value.to_s.strip
      return nil if text.blank?
      return text.to_i if text.match?(/\A\d+\z/)

      text.to_sym
    end

    def special_band?(band)
      band.is_a?(Symbol)
    end

    def browse_band_sort_key(band)
      # Keep Keelung T/R and Taoyuan trunk buses where 0–99 used to appear.
      return [ 0, -1 ] if band == :keelung_tr
      return [ 0, 0 ] if band == :taoyuan_trunk
      return [ 0, 499 ] if band == :taoyuan_tourist

      case band
      when Integer
        [ 0, band ]
      when Symbol
        [ 1, SPECIAL_BAND_ORDER.index(band) || SPECIAL_BAND_ORDER.length ]
      else
        [ 2, 0 ]
      end
    end

    def group_by_hundreds(routes)
      grouped = Hash.new { |hash, key| hash[key] = [] }

      Array(routes).each do |route|
        browse_bands(route["ref"], city_id: route["city_id"]).each do |band|
          grouped[band] << route
        end
      end

      grouped.sort_by { |band, _routes| browse_band_sort_key(band) }
    end

    def band_section(band)
      return :regular if band.is_a?(Integer) || band == :trunk || band == :new_taipei_trunk

      SECTION_BANDS.each do |section, bands|
        return section if bands.include?(band)
      end
      nil
    end

    def band_nested_section(band)
      NESTED_SECTIONS.each do |section, bands|
        return section if bands.include?(band)
      end
      nil
    end

    def section_bands(section)
      case section.to_sym
      when :regular then nil
      when :metro_bus then METRO_BUS_ALL_BANDS
      when :minibus then MINIBUS_SECTION_BANDS
      when :specialty then SPECIALTY_SECTION_BANDS
      else
        SECTION_BANDS[section.to_sym] || NESTED_SECTIONS[section.to_sym]
      end
    end

    # Metro-bus children: flat [:band, band, routes] entries in band order.
    # Taipei and New Taipei (including 新北捷運 feeders) sit side by side —
    # there is no separate New Taipei sub-fold.
    def metro_bus_children(by_band)
      METRO_BUS_ALL_BANDS.filter_map do |band|
        [ :band, band, by_band[band] ] if by_band.key?(band)
      end
    end

    # [[section_or_nil, payload], …] — payload is [[band, routes], …] or metro_bus_children.
    def group_by_sections(routes)
      bands = group_by_hundreds(routes)
      by_band = bands.to_h
      result = []

      prefix = bands.select do |band, _routes|
        !band.is_a?(Integer) && band_section(band).nil? && browse_band_sort_key(band).first.zero?
      end
      prefix.each { |band, band_routes| result << [ nil, [ [ band, band_routes ] ] ] }

      numeric = bands.select { |band, _routes| band.is_a?(Integer) }
      regular = numeric.dup
      regular << [ :trunk, by_band[:trunk] ] if by_band.key?(:trunk)
      regular << [ :new_taipei_trunk, by_band[:new_taipei_trunk] ] if by_band.key?(:new_taipei_trunk)
      result << [ :regular, regular ] if regular.any?

      BAND_SECTION_ORDER.each do |section|
        next if section == :regular

        if section == :metro_bus
          children = metro_bus_children(by_band)
          result << [ :metro_bus, children ] if children.any?
          next
        end

        nested = Array(SECTION_BANDS[section]).filter_map do |band|
          next unless by_band.key?(band)

          [ band, by_band[band] ]
        end
        result << [ section, nested ] if nested.any?
      end

      sectioned = {}
      prefix.each { |band, _routes| sectioned[band] = true }
      numeric.each { |band, _routes| sectioned[band] = true }
      sectioned[:trunk] = true if by_band.key?(:trunk)
      sectioned[:new_taipei_trunk] = true if by_band.key?(:new_taipei_trunk)
      SECTION_BANDS.each_value { |list| list.each { |band| sectioned[band] = true } }

      bands.each do |band, band_routes|
        next if sectioned[band]

        result << [ nil, [ [ band, band_routes ] ] ]
      end

      result
    end

    # Digest used by BusTimedDetours / 經三總 importer splits for the campus path.
    CAMPUS_DETOUR_SLUG = Digest::SHA1.hexdigest("繞駛三總")[0, 10].freeze

    # 繞駛三總 (campus inside) above the timed / 不經三總 sibling in the sidebar.
    def campus_span_rank(route)
      case route["campus_span"]
      when "inside" then 0
      when "outside" then 2
      else
        via = route["via"].to_s
        id = route["id"].to_s
        if via.include?("不繞駛三總")
          2
        elsif via.include?("繞駛三總") || id.end_with?("_#{CAMPUS_DETOUR_SLUG}") || id.include?("_#{CAMPUS_DETOUR_SLUG}_")
          0
        else
          1
        end
      end
    end

    def sort_routes(routes)
      Array(routes).sort_by do |route|
        [ route["ref"].to_s[/\d+/].to_i, route["ref"].to_s, campus_span_rank(route), route["id"].to_s ]
      end
    end

    # Highway-coach operators are assigned numeric blocks (國光 18xx, 和欣 75xx…).
    # Cluster route numbers so the sidebar can show e.g. "1751–1881、7000–7005".
    OPERATOR_REF_GAP = 100
    OPERATOR_REF_MAX_CLUSTERS = 5

    def operator_ref_ranges(routes, gap: OPERATOR_REF_GAP, max_clusters: OPERATOR_REF_MAX_CLUSTERS)
      numbers = Array(routes).filter_map { |route| route_number(route["ref"]) }.uniq.sort
      return [] if numbers.empty?

      clusters = []
      numbers.each do |number|
        if clusters.empty? || (number - clusters.last.last) > gap
          clusters << [ number ]
        else
          clusters.last << number
        end
      end

      labels = clusters.first(max_clusters).map do |cluster|
        low, high = cluster.first, cluster.last
        low == high ? low.to_s : "#{low}–#{high}"
      end
      labels << "…" if clusters.length > max_clusters
      labels
    end
  end
end
