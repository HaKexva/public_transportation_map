# frozen_string_literal: true

module Geojson
  module FerryCatalog
    COLOR = "#0891b2"

    # Pier coordinates prefer OSM amenity=ferry_terminal / marina nodes when available.

    # 高雄 鼓山－旗津渡輪：鼓山輪渡站 ↔ 旗津輪渡站（高市輪船）。
    # 端點對齊 OSM ferry ways 206356834 / 388956321。
    CIJIN_FALLBACK_STATIONS = [
      { ref: "CJ01", name: "鼓山輪渡站", name_en: "Gushan Ferry Terminal", lon: 120.269886, lat: 22.6197426 },
      { ref: "CJ02", name: "旗津輪渡站", name_en: "Cijin Ferry Terminal", lon: 120.2699716, lat: 22.613925 }
    ].freeze

    # 高雄 棧貳庫－旗津海上巴士：棧貳庫 KW2 海側 ↔ 旗津輪渡站（不停鼓山）。
    # 航跡見 fallback_tracks/kw2_cijin_ferry.json（自 OSM 598234481 裁掉鼓山段）。
    KW2_CIJIN_FALLBACK_STATIONS = [
      { ref: "KW01", name: "棧貳庫碼頭", name_en: "KW2 Pier", lon: 120.2768925, lat: 22.6187199 },
      { ref: "KW02", name: "旗津輪渡站", name_en: "Cijin Ferry Terminal", lon: 120.2699716, lat: 22.613925 }
    ].freeze

    # 淡水－八里渡輪：淡水渡船頭 ↔ 八里渡船頭。
    TAMSUI_BALI_FALLBACK_STATIONS = [
      { ref: "TB01", name: "淡水渡船頭", name_en: "Tamsui Ferry Pier", lon: 121.4390, lat: 25.1696 },
      { ref: "TB02", name: "八里渡船頭", name_en: "Bali Ferry Pier", lon: 121.4359, lat: 25.1593 }
    ].freeze

    # 淡水河藍色公路：大稻埕 ↔ 關渡 ↔ 淡水客船碼頭。
    # 關渡：OSM ferry_terminal 關渡碼頭 (node 6779477858)。
    DADAOCHENG_TAMSUI_FALLBACK_STATIONS = [
      { ref: "DT01", name: "大稻埕碼頭", name_en: "Dadaocheng Wharf", lon: 121.5073, lat: 25.0567 },
      { ref: "DT02", name: "關渡碼頭", name_en: "Guandu Wharf", lon: 121.4605776, lat: 25.1206272 },
      { ref: "DT03", name: "淡水客船碼頭", name_en: "Tamsui Passenger Pier", lon: 121.4373, lat: 25.1707 }
    ].freeze

    # 淡水－漁人碼頭：淡水客船碼頭 ↔ 漁人碼頭客船碼頭（情人橋側）。
    TAMSUI_FISHERMANS_FALLBACK_STATIONS = [
      { ref: "TF01", name: "淡水客船碼頭", name_en: "Tamsui Passenger Pier", lon: 121.4373, lat: 25.1707 },
      { ref: "TF02", name: "淡水漁人碼頭", name_en: "Tamsui Fisherman's Wharf", lon: 121.4083, lat: 25.1831 }
    ].freeze

    # 東港－小琉球渡輪：東琉線船運服務中心 ↔ 大福漁港。
    LIUQIU_FALLBACK_STATIONS = [
      { ref: "LQ01", name: "東琉線船運服務中心", name_en: "Dongliu Ferry Center", lon: 120.4443, lat: 22.4686 },
      { ref: "LQ02", name: "小琉球大福漁港", name_en: "Liuqiu Dafu Harbor", lon: 120.3746, lat: 22.3342 }
    ].freeze

    # 日月潭觀光渡輪：水社 → 玄光 → 伊達邵 → 水社（逆時針三站環湖；朝霧非一般停靠）。
    SUN_MOON_LAKE_FALLBACK_STATIONS = [
      { ref: "SML01", name: "水社碼頭", name_en: "Shuishe Pier", lon: 120.9119464, lat: 23.8643912 },
      { ref: "SML02", name: "玄光碼頭", name_en: "Xuanguang Pier", lon: 120.9129933, lat: 23.8530394 },
      { ref: "SML03", name: "伊達邵碼頭", name_en: "Ita Thao Pier", lon: 120.9287701, lat: 23.8495606 }
    ].freeze

    # 富岡－綠島渡輪：富岡漁港 ↔ 綠島南寮漁港。
    GREEN_ISLAND_FALLBACK_STATIONS = [
      { ref: "GI01", name: "富岡漁港", name_en: "Fugang Harbor", lon: 121.1925, lat: 22.7917 },
      { ref: "GI02", name: "綠島南寮漁港", name_en: "Green Island Nanliao Harbor", lon: 121.4746, lat: 22.6589 }
    ].freeze

    # 富岡－蘭嶼渡輪：富岡漁港 ↔ 蘭嶼開元港（椰油）。
    ORCHID_ISLAND_FALLBACK_STATIONS = [
      { ref: "OI01", name: "富岡漁港", name_en: "Fugang Harbor", lon: 121.1925, lat: 22.7917 },
      { ref: "OI02", name: "蘭嶼開元港", name_en: "Orchid Island Kaiyuan Harbor", lon: 121.5082, lat: 22.0584 }
    ].freeze

    # 嘉義布袋－澎湖馬公：布袋商港 ↔ 馬公商港。
    BUDAI_PENGHU_FALLBACK_STATIONS = [
      { ref: "BP01", name: "布袋商港", name_en: "Budai Commercial Port", lon: 120.1396, lat: 23.3799 },
      { ref: "BP02", name: "馬公商港", name_en: "Magong Commercial Port", lon: 119.5641, lat: 23.5636 }
    ].freeze

    # 高雄－澎湖馬公：新濱碼頭 ↔ 馬公商港（台華輪等）。
    KAOHSIUNG_PENGHU_FALLBACK_STATIONS = [
      { ref: "KP01", name: "新濱碼頭", name_en: "Xinbin Pier", lon: 120.2726, lat: 22.6199 },
      { ref: "KP02", name: "馬公商港", name_en: "Magong Commercial Port", lon: 119.5641, lat: 23.5636 }
    ].freeze

    # 基隆－馬祖南竿：基隆港西岸客運中心 ↔ 南竿福澳港旅運大樓。
    # 東引另見 nangan_dongyin_ferry（同船隊島際短程／續航不畫進本線）。
    KEELUNG_MATSU_FALLBACK_STATIONS = [
      { ref: "KM01", name: "基隆港西岸客運中心", name_en: "Keelung West Passenger Terminal", lon: 121.7416, lat: 25.1351 },
      { ref: "KM02", name: "南竿福澳港", name_en: "Nangan Fu'ao Harbor", lon: 119.9436, lat: 26.1612 }
    ].freeze


    # 高雄 前鎮－中洲渡輪：前鎮輪渡站 ↔ 中洲輪渡站（高市輪船）。
    QIANZHEN_ZHONGZHOU_FALLBACK_STATIONS = [
      { ref: "QZ01", name: "前鎮輪渡站", name_en: "Cianjhen Ferry Terminal", lon: 120.3066, lat: 22.5873 },
      { ref: "QZ02", name: "中洲輪渡站", name_en: "Jhongzhou Ferry Terminal", lon: 120.2990, lat: 22.5757 }
    ].freeze

    # 蘇澳－花蓮蘇花藍色公路：蘇澳港 ↔ 花蓮港23號碼頭（麗娜輪）。
    SUAOHUALIEN_FALLBACK_STATIONS = [
      { ref: "SH01", name: "蘇澳港", name_en: "Suao Port", lon: 121.8736, lat: 24.5911 },
      { ref: "SH02", name: "花蓮港23號碼頭", name_en: "Hualien Port Wharf 23", lon: 121.6343, lat: 23.9878 }
    ].freeze

    # 淡水－八里左岸：淡水客船 ↔ 八里左岸 ↔ 漁人碼頭（航跡見 fallback_tracks/tamsui_left_bank_ferry.json）。
    # 碼頭：OSM ferry_terminal 6779497927 / 6777805814 / 9989764684。
    TAMSUI_LEFT_BANK_FALLBACK_STATIONS = [
      { ref: "TL01", name: "淡水客船碼頭", name_en: "Tamsui Passenger Pier", lon: 121.4372833, lat: 25.1706932 },
      { ref: "TL02", name: "八里左岸碼頭", name_en: "Bali Left Bank Pier", lon: 121.4316118, lat: 25.1613539 },
      { ref: "TL03", name: "淡水漁人碼頭", name_en: "Tamsui Fisherman's Wharf", lon: 121.4082695, lat: 25.1831278 }
    ].freeze

    # 澎湖 馬公－望安－七美：馬公第三漁港 ↔ 潭門漁港 ↔ 南滬港（南海之星）。
    MAGONG_WANGAN_QIMEI_FALLBACK_STATIONS = [
      { ref: "MW01", name: "馬公第三漁港", name_en: "Magong No.3 Fishing Harbor", lon: 119.5747, lat: 23.5643 },
      { ref: "MW02", name: "潭門漁港", name_en: "Tanmen Harbor", lon: 119.5083, lat: 23.3619 },
      { ref: "MW03", name: "南滬港", name_en: "Nanhu Harbor", lon: 119.4188, lat: 23.1946 }
    ].freeze

    # 澎湖 馬公－將軍－望安：馬公第三漁港 ↔ 將軍南漁港 ↔ 潭門漁港（光正輪）。
    # 將軍南漁港：OSM ferry_terminal 將軍漁港 (node 6782876596) on 將軍澳嶼 SW shore.
    MAGONG_JIANGJUN_WANGAN_FALLBACK_STATIONS = [
      { ref: "MJ01", name: "馬公第三漁港", name_en: "Magong No.3 Fishing Harbor", lon: 119.5747, lat: 23.5643 },
      { ref: "MJ02", name: "將軍南漁港", name_en: "Jiangjun South Harbor", lon: 119.5205, lat: 23.3628 },
      { ref: "MJ03", name: "潭門漁港", name_en: "Tanmen Harbor", lon: 119.5083, lat: 23.3619 }
    ].freeze

    # 澎湖 馬公－虎井：馬公第三漁港 ↔ 虎井漁港。
    MAGONG_HUJING_FALLBACK_STATIONS = [
      { ref: "MH01", name: "馬公第三漁港", name_en: "Magong No.3 Fishing Harbor", lon: 119.5747, lat: 23.5643 },
      { ref: "MH02", name: "虎井漁港", name_en: "Hujing Harbor", lon: 119.5169, lat: 23.4873 }
    ].freeze

    # 澎湖 馬公－桶盤：馬公第三漁港 ↔ 桶盤漁港。
    MAGONG_TONGPAN_FALLBACK_STATIONS = [
      { ref: "MT01", name: "馬公第三漁港", name_en: "Magong No.3 Fishing Harbor", lon: 119.5747, lat: 23.5643 },
      { ref: "MT02", name: "桶盤漁港", name_en: "Tongpan Harbor", lon: 119.5580, lat: 23.5320 }
    ].freeze

    # 澎湖 馬公－花嶼：馬公第三漁港 ↔ 花嶼漁港。
    MAGONG_HUAYU_FALLBACK_STATIONS = [
      { ref: "HY01", name: "馬公第三漁港", name_en: "Magong No.3 Fishing Harbor", lon: 119.5747, lat: 23.5643 },
      { ref: "HY02", name: "花嶼漁港", name_en: "Huayu Harbor", lon: 119.3220, lat: 23.3920 }
    ].freeze

    # 澎湖 赤崁－吉貝：赤崁漁港 ↔ 吉貝漁港（白沙之星）。
    GIKAN_JIBEI_FALLBACK_STATIONS = [
      { ref: "GJ01", name: "赤崁漁港", name_en: "Chikan Harbor", lon: 119.6045, lat: 23.6666 },
      { ref: "GJ02", name: "吉貝漁港", name_en: "Jibei Harbor", lon: 119.6150, lat: 23.7900 }
    ].freeze

    # 澎湖 岐頭－員貝：岐頭漁港 ↔ 員貝漁港。
    QITOU_YUANBEI_FALLBACK_STATIONS = [
      { ref: "QY01", name: "岐頭漁港", name_en: "Qitou Harbor", lon: 119.6092, lat: 23.6484 },
      { ref: "QY02", name: "員貝漁港", name_en: "Yuanbei Harbor", lon: 119.6304, lat: 23.6468 }
    ].freeze

    # 澎湖 岐頭－鳥嶼：岐頭漁港 ↔ 鳥嶼漁港。
    QITOU_NIAOYU_FALLBACK_STATIONS = [
      { ref: "QN01", name: "岐頭漁港", name_en: "Qitou Harbor", lon: 119.6092, lat: 23.6484 },
      { ref: "QN02", name: "鳥嶼漁港", name_en: "Niaoyu Harbor", lon: 119.6575, lat: 23.6600 }
    ].freeze

    # 澎湖 望安－將軍：潭門漁港 ↔ 將軍南漁港。
    # 將軍南漁港：same OSM ferry_terminal as MAGONG_JIANGJUN_WANGAN_FALLBACK_STATIONS.
    WANGAN_JIANGJUN_FALLBACK_STATIONS = [
      { ref: "WJ01", name: "潭門漁港", name_en: "Tanmen Harbor", lon: 119.5083, lat: 23.3619 },
      { ref: "WJ02", name: "將軍南漁港", name_en: "Jiangjun South Harbor", lon: 119.5205, lat: 23.3628 }
    ].freeze

    # 金門 水頭－烈嶼九宮：水頭碼頭 ↔ 九宮碼頭。
    JINMEN_LIEYU_FALLBACK_STATIONS = [
      { ref: "JL01", name: "水頭碼頭", name_en: "Shuitou Pier", lon: 118.2871, lat: 24.4157 },
      { ref: "JL02", name: "九宮碼頭", name_en: "Jiugong Pier", lon: 118.2634, lat: 24.4259 }
    ].freeze

    # 馬祖 南竿－北竿：南竿福澳港 ↔ 北竿白沙碼頭。
    # 白沙：OSM ferry_terminal 白沙港 (matches track end of way 732148327).
    NANGAN_BEIGANG_FALLBACK_STATIONS = [
      { ref: "NB01", name: "南竿福澳港", name_en: "Nangan Fu'ao Harbor", lon: 119.9436, lat: 26.1612 },
      { ref: "NB02", name: "北竿白沙碼頭", name_en: "Beigan Baisha Pier", lon: 119.9685, lat: 26.2052 }
    ].freeze

    # 馬祖 南竿－莒光：南竿福澳港 ↔ 西莒青帆碼頭 ↔ 東莒猛澳碼頭。
    # 猛澳：OSM ferry_terminal 東莒碼頭 / 猛澳港 (node near 119.9642, 25.9579).
    NANGAN_JUGUANG_FALLBACK_STATIONS = [
      { ref: "NJ01", name: "南竿福澳港", name_en: "Nangan Fu'ao Harbor", lon: 119.9436, lat: 26.1612 },
      { ref: "NJ02", name: "西莒青帆碼頭", name_en: "Xiju Qingfan Pier", lon: 119.9333, lat: 25.9677 },
      { ref: "NJ03", name: "東莒猛澳碼頭", name_en: "Dongju Mengao Pier", lon: 119.9642, lat: 25.9579 }
    ].freeze

    # 馬祖 西莒－東莒：西莒青帆碼頭 ↔ 東莒猛澳碼頭。
    XIJU_DONGJU_FALLBACK_STATIONS = [
      { ref: "XD01", name: "西莒青帆碼頭", name_en: "Xiju Qingfan Pier", lon: 119.9333, lat: 25.9677 },
      { ref: "XD02", name: "東莒猛澳碼頭", name_en: "Dongju Mengao Pier", lon: 119.9642, lat: 25.9579 }
    ].freeze

    # 馬祖 南竿－東引：南竿福澳港 ↔ 東引中柱碼頭（臺馬輪）。
    NANGAN_DONGYIN_FALLBACK_STATIONS = [
      { ref: "ND01", name: "南竿福澳港", name_en: "Nangan Fu'ao Harbor", lon: 119.9436, lat: 26.1612 },
      { ref: "ND02", name: "東引中柱碼頭", name_en: "Dongyin Zhongzhu Pier", lon: 120.4850, lat: 26.3600 }
    ].freeze

    # 東港－小琉球白沙尾：東港漁港 ↔ 白沙尾漁港（民營）。
    DONGGANG_BAISHA_FALLBACK_STATIONS = [
      { ref: "DB01", name: "東港漁港", name_en: "Donggang Harbor", lon: 120.4443, lat: 22.4686 },
      { ref: "DB02", name: "白沙尾漁港", name_en: "Baishawei Harbor", lon: 120.3874, lat: 22.3508 }
    ].freeze

    # 鹽埔－小琉球大福：鹽埔漁港 ↔ 大福漁港。
    YANPU_DAFU_FALLBACK_STATIONS = [
      { ref: "YD01", name: "鹽埔漁港", name_en: "Yanpu Harbor", lon: 120.4357, lat: 22.4714 },
      { ref: "YD02", name: "小琉球大福漁港", name_en: "Liuqiu Dafu Harbor", lon: 120.3746, lat: 22.3342 }
    ].freeze

    # 後壁湖－蘭嶼：後壁湖漁港 ↔ 蘭嶼開元港（恆星號）。
    HOUBIHU_LANYU_FALLBACK_STATIONS = [
      { ref: "HL01", name: "後壁湖漁港", name_en: "Houbihu Harbor", lon: 120.7430, lat: 24.9920 },
      { ref: "HL02", name: "蘭嶼開元港", name_en: "Orchid Island Kaiyuan Harbor", lon: 121.5082, lat: 22.0584 }
    ].freeze

    FALLBACK_STATIONS_BY_SLUG = {
      "cijin_ferry" => CIJIN_FALLBACK_STATIONS,
      "kw2_cijin_ferry" => KW2_CIJIN_FALLBACK_STATIONS,
      "tamsui_bali_ferry" => TAMSUI_BALI_FALLBACK_STATIONS,
      "dadaocheng_tamsui_ferry" => DADAOCHENG_TAMSUI_FALLBACK_STATIONS,
      "tamsui_fishermans_wharf_ferry" => TAMSUI_FISHERMANS_FALLBACK_STATIONS,
      "liuqiu_ferry" => LIUQIU_FALLBACK_STATIONS,
      "sun_moon_lake_ferry" => SUN_MOON_LAKE_FALLBACK_STATIONS,
      "green_island_ferry" => GREEN_ISLAND_FALLBACK_STATIONS,
      "orchid_island_ferry" => ORCHID_ISLAND_FALLBACK_STATIONS,
      "budai_penghu_ferry" => BUDAI_PENGHU_FALLBACK_STATIONS,
      "kaohsiung_penghu_ferry" => KAOHSIUNG_PENGHU_FALLBACK_STATIONS,
      "keelung_matsu_ferry" => KEELUNG_MATSU_FALLBACK_STATIONS,
      "qianzhen_zhongzhou_ferry" => QIANZHEN_ZHONGZHOU_FALLBACK_STATIONS,
      "suaohualien_ferry" => SUAOHUALIEN_FALLBACK_STATIONS,
      "tamsui_left_bank_ferry" => TAMSUI_LEFT_BANK_FALLBACK_STATIONS,
      "magong_wangan_qimei_ferry" => MAGONG_WANGAN_QIMEI_FALLBACK_STATIONS,
      "magong_jiangjun_wangan_ferry" => MAGONG_JIANGJUN_WANGAN_FALLBACK_STATIONS,
      "magong_hujing_ferry" => MAGONG_HUJING_FALLBACK_STATIONS,
      "magong_tongpan_ferry" => MAGONG_TONGPAN_FALLBACK_STATIONS,
      "magong_huayu_ferry" => MAGONG_HUAYU_FALLBACK_STATIONS,
      "gikan_jibei_ferry" => GIKAN_JIBEI_FALLBACK_STATIONS,
      "qitou_yuanbei_ferry" => QITOU_YUANBEI_FALLBACK_STATIONS,
      "qitou_niaoyu_ferry" => QITOU_NIAOYU_FALLBACK_STATIONS,
      "wangan_jiangjun_ferry" => WANGAN_JIANGJUN_FALLBACK_STATIONS,
      "jinmen_lieyu_ferry" => JINMEN_LIEYU_FALLBACK_STATIONS,
      "nangan_beigang_ferry" => NANGAN_BEIGANG_FALLBACK_STATIONS,
      "nangan_juguang_ferry" => NANGAN_JUGUANG_FALLBACK_STATIONS,
      "xiju_dongju_ferry" => XIJU_DONGJU_FALLBACK_STATIONS,
      "nangan_dongyin_ferry" => NANGAN_DONGYIN_FALLBACK_STATIONS,
      "donggang_baisha_ferry" => DONGGANG_BAISHA_FALLBACK_STATIONS,
      "yanpu_dafu_ferry" => YANPU_DAFU_FALLBACK_STATIONS,
      "houbihu_lanyu_ferry" => HOUBIHU_LANYU_FALLBACK_STATIONS
    }.freeze

    # OSM ferry ways verified 2026-11 against api.openstreetmap.org.
    # Harbor / island routes use published route=ferry geometry instead of
    # pier-to-pier chords that cut across land.
    LINES = [
      MetroLine.ferry(
        slug: "cijin_ferry",
        name: "鼓山－旗津渡輪",
        name_en: "Gushan–Cijin Ferry",
        ref: "CJ",
        color: COLOR,
        station_ref_prefix: "CJ",
        # One direction only (鼓山→旗津). Including return way 388956320
        # stitches an out-and-back that looks like a fork.
        way_ids: [ 206356834, 388956321 ]
      ),
      MetroLine.ferry(
        slug: "kw2_cijin_ferry",
        name: "棧貳庫－旗津海上巴士",
        name_en: "KW2–Cijin Sea Bus",
        ref: "KW",
        color: COLOR,
        station_ref_prefix: "KW",
        # OSM way is 鼓山－棧貳庫－旗津; geometry trimmed to KW2－旗津 via fallback track.
        way_ids: [ 598234481 ]
      ),
      MetroLine.ferry(
        slug: "tamsui_bali_ferry",
        name: "淡水－八里渡輪",
        name_en: "Tamsui–Bali Ferry",
        ref: "TB",
        color: COLOR,
        station_ref_prefix: "TB",
        way_ids: [ 726025952 ]
      ),
      MetroLine.ferry(
        slug: "dadaocheng_tamsui_ferry",
        name: "大稻埕－關渡－淡水藍色公路",
        name_en: "Dadaocheng–Guandu–Tamsui Blue Highway",
        ref: "DT",
        color: COLOR,
        station_ref_prefix: "DT",
        way_ids: [ 722737166 ]
      ),
      MetroLine.ferry(
        slug: "tamsui_fishermans_wharf_ferry",
        name: "淡水－漁人碼頭",
        name_en: "Tamsui–Fisherman's Wharf Ferry",
        ref: "TF",
        color: COLOR,
        station_ref_prefix: "TF",
        way_ids: [ 722558475 ]
      ),
      MetroLine.ferry(
        slug: "liuqiu_ferry",
        name: "東港－小琉球渡輪",
        name_en: "Donggang–Liuqiu Ferry",
        ref: "LQ",
        color: COLOR,
        station_ref_prefix: "LQ",
        way_ids: [ 641397019 ]
      ),
      MetroLine.ferry(
        slug: "sun_moon_lake_ferry",
        name: "日月潭觀光渡輪",
        name_en: "Sun Moon Lake Ferry",
        ref: "SML",
        color: COLOR,
        station_ref_prefix: "SML",
        # OSM lake ways; geometry overridden as 水社→玄光→伊達邵→水社 triangle
        # (stitching all four ways produced a self-crossing X that included 朝霧).
        way_ids: [ 688233950, 528958443, 688233951 ]
      ),
      MetroLine.ferry(
        slug: "green_island_ferry",
        name: "富岡－綠島渡輪",
        name_en: "Fugang–Green Island Ferry",
        ref: "GI",
        color: COLOR,
        station_ref_prefix: "GI",
        way_ids: [ 727946094 ]
      ),
      MetroLine.ferry(
        slug: "orchid_island_ferry",
        name: "富岡－蘭嶼渡輪",
        name_en: "Fugang–Orchid Island Ferry",
        ref: "OI",
        color: COLOR,
        station_ref_prefix: "OI",
        way_ids: [ 182147910 ]
      ),
      MetroLine.ferry(
        slug: "budai_penghu_ferry",
        name: "布袋－馬公渡輪",
        name_en: "Budai–Magong Ferry",
        ref: "BP",
        color: COLOR,
        station_ref_prefix: "BP",
        way_ids: [ 234004132 ]
      ),
      MetroLine.ferry(
        slug: "kaohsiung_penghu_ferry",
        name: "高雄－馬公渡輪",
        name_en: "Kaohsiung–Magong Ferry",
        ref: "KP",
        color: COLOR,
        station_ref_prefix: "KP",
        way_ids: [ 723858526 ]
      ),
      MetroLine.ferry(
        slug: "keelung_matsu_ferry",
        name: "基隆－南竿渡輪",
        name_en: "Keelung–Nangan Ferry",
        ref: "KM",
        color: COLOR,
        station_ref_prefix: "KM",
        way_ids: [ 727506857 ]
      ),
      MetroLine.ferry(
        slug: "qianzhen_zhongzhou_ferry",
        name: "前鎮－中洲渡輪",
        name_en: "Cianjhen–Jhongzhou Ferry",
        ref: "QZ",
        color: COLOR,
        station_ref_prefix: "QZ",
        way_ids: [ 206354993 ]
      ),
      MetroLine.ferry(
        slug: "suaohualien_ferry",
        name: "蘇澳－花蓮渡輪",
        name_en: "Suao–Hualien Ferry",
        ref: "SH",
        color: COLOR,
        station_ref_prefix: "SH",
        way_ids: [ 723550623 ]
      ),
      MetroLine.ferry(
        slug: "tamsui_left_bank_ferry",
        name: "淡水－八里左岸渡輪",
        name_en: "Tamsui–Bali Left Bank Ferry",
        ref: "TL",
        color: COLOR,
        station_ref_prefix: "TL",
        # Labelled OSM ferry ways; geometry overridden by fallback_tracks/tamsui_left_bank_ferry.json
        # (722558480 cut inland near 淡江大橋). Fisherman approach from waterway 722558475.
        way_ids: [ 722558479, 722558480 ]
      ),
      MetroLine.ferry(
        slug: "magong_wangan_qimei_ferry",
        name: "馬公－望安－七美渡輪",
        name_en: "Magong–Wangan–Qimei Ferry",
        ref: "MW",
        color: COLOR,
        station_ref_prefix: "MW",
        way_ids: [ 722960883 ]
      ),
      MetroLine.ferry(
        slug: "magong_jiangjun_wangan_ferry",
        name: "馬公－將軍－望安渡輪",
        name_en: "Magong–Jiangjun–Wangan Ferry",
        ref: "MJ",
        color: COLOR,
        station_ref_prefix: "MJ",
        way_ids: [ 744944316 ]
      ),
      MetroLine.ferry(
        slug: "magong_hujing_ferry",
        name: "馬公－虎井渡輪",
        name_en: "Magong–Hujing Ferry",
        ref: "MH",
        color: COLOR,
        station_ref_prefix: "MH",
        way_ids: [ 723156494 ]
      ),
      MetroLine.ferry(
        slug: "magong_tongpan_ferry",
        name: "馬公－桶盤渡輪",
        name_en: "Magong–Tongpan Ferry",
        ref: "MT",
        color: COLOR,
        station_ref_prefix: "MT",
        way_ids: [ 723146564 ]
      ),
      MetroLine.ferry(
        slug: "magong_huayu_ferry",
        name: "馬公－花嶼渡輪",
        name_en: "Magong–Huayu Ferry",
        ref: "HY",
        color: COLOR,
        station_ref_prefix: "HY",
        way_ids: [ 727941980 ]
      ),
      MetroLine.ferry(
        slug: "gikan_jibei_ferry",
        name: "赤崁－吉貝渡輪",
        name_en: "Chikan–Jibei Ferry",
        ref: "GJ",
        color: COLOR,
        station_ref_prefix: "GJ",
        way_ids: [ 723166725 ]
      ),
      MetroLine.ferry(
        slug: "qitou_yuanbei_ferry",
        name: "岐頭－員貝渡輪",
        name_en: "Qitou–Yuanbei Ferry",
        ref: "QY",
        color: COLOR,
        station_ref_prefix: "QY",
        way_ids: [ 723160698 ]
      ),
      MetroLine.ferry(
        slug: "qitou_niaoyu_ferry",
        name: "岐頭－鳥嶼渡輪",
        name_en: "Qitou–Niaoyu Ferry",
        ref: "QN",
        color: COLOR,
        station_ref_prefix: "QN",
        way_ids: [ 723161981 ]
      ),
      MetroLine.ferry(
        slug: "wangan_jiangjun_ferry",
        name: "望安－將軍渡輪",
        name_en: "Wangan–Jiangjun Ferry",
        ref: "WJ",
        color: COLOR,
        station_ref_prefix: "WJ",
        way_ids: [ 727519275 ]
      ),
      MetroLine.ferry(
        slug: "jinmen_lieyu_ferry",
        name: "金門－烈嶼渡輪",
        name_en: "Kinmen–Lieyu Ferry",
        ref: "JL",
        color: COLOR,
        station_ref_prefix: "JL",
        way_ids: [ 435002819 ]
      ),
      MetroLine.ferry(
        slug: "nangan_beigang_ferry",
        name: "南竿－北竿渡輪",
        name_en: "Nangan–Beigan Ferry",
        ref: "NB",
        color: COLOR,
        station_ref_prefix: "NB",
        way_ids: [ 732148327 ]
      ),
      MetroLine.ferry(
        slug: "nangan_juguang_ferry",
        name: "南竿－莒光渡輪",
        name_en: "Nangan–Juguang Ferry",
        ref: "NJ",
        color: COLOR,
        station_ref_prefix: "NJ",
        way_ids: [ 674412763 ]
      ),
      MetroLine.ferry(
        slug: "xiju_dongju_ferry",
        name: "西莒－東莒渡輪",
        name_en: "Xiju–Dongju Ferry",
        ref: "XD",
        color: COLOR,
        station_ref_prefix: "XD",
        way_ids: [ 674412760 ]
      ),
      MetroLine.ferry(
        slug: "nangan_dongyin_ferry",
        name: "南竿－東引渡輪",
        name_en: "Nangan–Dongyin Ferry",
        ref: "ND",
        color: COLOR,
        station_ref_prefix: "ND",
        way_ids: [ 1085607672 ]
      ),
      MetroLine.ferry(
        slug: "donggang_baisha_ferry",
        name: "東港－白沙尾渡輪",
        name_en: "Donggang–Baishawei Ferry",
        ref: "DB",
        color: COLOR,
        station_ref_prefix: "DB",
        way_ids: [ 39762317 ]
      ),
      MetroLine.ferry(
        slug: "yanpu_dafu_ferry",
        name: "鹽埔－大福渡輪",
        name_en: "Yanpu–Dafu Ferry",
        ref: "YD",
        color: COLOR,
        station_ref_prefix: "YD",
        way_ids: [ 843351534 ]
      ),
      MetroLine.ferry(
        slug: "houbihu_lanyu_ferry",
        name: "後壁湖－蘭嶼渡輪",
        name_en: "Houbihu–Orchid Island Ferry",
        ref: "HL",
        color: COLOR,
        station_ref_prefix: "HL",
        way_ids: [ 229781412 ]
      )
    ].freeze
  end
end
