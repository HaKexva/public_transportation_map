# frozen_string_literal: true

module Transit
  # Representative published times for Geojson::FerryCatalog lines.
  # Urban lines are headways. Island lines are a few daily trips.
  # Weather and seasonal notices override these; lines without an entry are not routed.
  module FerryScheduleCatalog
    NOTE = "公開班次的代表時刻，天候停航或季節調整時以船公司公告為準。"

    # Sidebar folds — geographic service areas, not operators.
    REGIONS = {
      "penghu" => { name: "澎湖", name_en: "Penghu" },
      "kinmen" => { name: "金門", name_en: "Kinmen" },
      "matsu" => { name: "馬祖", name_en: "Matsu" },
      "lanyu_green_island" => { name: "蘭嶼綠島", name_en: "Lanyu & Green Island" },
      "liuqiu" => { name: "小琉球", name_en: "Liuqiu" },
      "tamsui_river" => { name: "淡水河", name_en: "Tamsui River" },
      "cijin" => { name: "旗津", name_en: "Cijin" },
      "other" => { name: "其他", name_en: "Other" }
    }.freeze

    REGION_ORDER = REGIONS.keys.freeze

    ROUTES = {
      "cijin_ferry" => {
        region: "cijin",
        operator: "高雄市輪船公司",
        operator_en: "Kaohsiung City Shipping Co.",
        source: "高雄市輪船公司鼓山－旗津線，日間約 10 分一班、航程約 5 分。#{NOTE}",
        headways: [
          { calendar: "daily", direction: "both", start: "06:00", end: "22:00", every: 10, ride: [ 5 ] }
        ]
      },
      "kw2_cijin_ferry" => {
        region: "cijin",
        operator: "高雄市輪船公司",
        operator_en: "Kaohsiung City Shipping Co.",
        source: "棧貳庫－旗津海上巴士，日間約 30 分一班。#{NOTE}",
        headways: [
          { calendar: "daily", direction: "both", start: "10:00", end: "18:00", every: 30, ride: [ 15 ] }
        ]
      },
      "tamsui_bali_ferry" => {
        region: "tamsui_river",
        operator: "新北市淡水渡船",
        operator_en: "New Taipei Tamsui Ferry",
        source: "新北市淡水－八里渡船，日間約 15 分一班、航程約 10 分。#{NOTE}",
        headways: [
          { calendar: "daily", direction: "both", start: "07:00", end: "19:00", every: 15, ride: [ 10 ] }
        ]
      },
      "dadaocheng_tamsui_ferry" => {
        region: "tamsui_river",
        operator: "藍色公路",
        operator_en: "Taipei Blue Highway",
        source: "淡水河藍色公路（大稻埕－關渡－淡水），日間約 60 分一班。#{NOTE}",
        headways: [
          { calendar: "daily", direction: "both", start: "09:00", end: "17:00", every: 60, ride: [ 30, 25 ] }
        ]
      },
      "tamsui_fishermans_wharf_ferry" => {
        region: "tamsui_river",
        operator: "藍色公路",
        operator_en: "Taipei Blue Highway",
        source: "淡水－漁人碼頭客船，日間約 30 分一班。#{NOTE}",
        headways: [
          { calendar: "daily", direction: "both", start: "09:00", end: "18:00", every: 30, ride: [ 20 ] }
        ]
      },
      "liuqiu_ferry" => {
        region: "liuqiu",
        operator: "東琉線船運",
        operator_en: "Dongliu Ferry",
        source: "東港－小琉球東琉線，日間約 30 分一班、航程約 30 分。#{NOTE}",
        headways: [
          { calendar: "daily", direction: "both", start: "07:00", end: "17:30", every: 30, ride: [ 30 ] }
        ]
      },
      "sun_moon_lake_ferry" => {
        region: "other",
        operator: "日月潭遊艇",
        operator_en: "Sun Moon Lake Ferry",
        source: "日月潭三站環湖（水社→玄光→伊達邵→水社），日間約 20 分一班、全程約 1.5 小時。#{NOTE}",
        headways: [
          { calendar: "daily", direction: "forward", start: "09:00", end: "17:00", every: 20, ride: [ 20, 25, 30 ] }
        ]
      },
      "green_island_ferry" => {
        region: "lanyu_green_island",
        operator: "綠島航線船運",
        operator_en: "Green Island Ferry",
        source: "富岡－綠島，代表班次航程約 50 分。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "09:00", "09:50" ] },
          { calendar: "daily", direction: "forward", times: [ "14:00", "14:50" ] },
          { calendar: "daily", direction: "reverse", times: [ "10:30", "11:20" ] },
          { calendar: "daily", direction: "reverse", times: [ "15:30", "16:20" ] }
        ]
      },
      "orchid_island_ferry" => {
        region: "lanyu_green_island",
        operator: "蘭嶼航線船運",
        operator_en: "Orchid Island Ferry",
        source: "富岡－蘭嶼，代表班次航程約 2.5 小時。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "09:30", "12:00" ] },
          { calendar: "daily", direction: "reverse", times: [ "14:00", "16:30" ] }
        ]
      },
      "budai_penghu_ferry" => {
        region: "penghu",
        operator: "台華輪／布袋航線",
        operator_en: "Taihwa / Budai–Penghu Ferry",
        source: "布袋－馬公，代表夜間去程與日間回程。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "21:00", "02:00" ] },
          { calendar: "daily", direction: "reverse", times: [ "10:00", "15:00" ] }
        ]
      },
      "kaohsiung_penghu_ferry" => {
        region: "penghu",
        operator: "台華輪",
        operator_en: "Taihwa Ferry",
        source: "高雄－馬公，代表日間去程與夜間回程。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "11:00", "16:30" ] },
          { calendar: "daily", direction: "reverse", times: [ "21:30", "03:00" ] }
        ]
      },
      "keelung_matsu_ferry" => {
        region: "matsu",
        operator: "台馬之星",
        operator_en: "Tai Ma Star Ferry",
        source: "基隆－南竿（臺馬之星／新臺馬輪），代表夜航約 10 小時；東引另見南竿－東引航線。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "21:00", "07:00" ] },
          { calendar: "daily", direction: "reverse", times: [ "11:00", "21:00" ] }
        ]
      },
      "qianzhen_zhongzhou_ferry" => {
        region: "cijin",
        operator: "高雄市輪船公司",
        operator_en: "Kaohsiung City Shipping Co.",
        source: "前鎮－中洲渡輪，日間約 15 分一班、航程約 10 分。#{NOTE}",
        headways: [
          { calendar: "daily", direction: "both", start: "06:00", end: "22:00", every: 15, ride: [ 10 ] }
        ]
      },
      "suaohualien_ferry" => {
        region: "other",
        operator: "東聯航運",
        operator_en: "Eastern Joint Shipping",
        source: "蘇澳－花蓮蘇花藍色公路（麗娜輪），代表班次航程約 2 小時 30 分。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "09:00", "11:30" ] },
          { calendar: "daily", direction: "reverse", times: [ "14:00", "16:30" ] }
        ]
      },
      "tamsui_left_bank_ferry" => {
        region: "tamsui_river",
        operator: "藍色公路",
        operator_en: "Taipei Blue Highway",
        source: "淡水－八里左岸客船，日間約 30 分一班、航程約 15 分。#{NOTE}",
        headways: [
          { calendar: "daily", direction: "both", start: "07:00", end: "19:00", every: 30, ride: [ 15, 15 ] }
        ]
      },
      "magong_wangan_qimei_ferry" => {
        region: "penghu",
        operator: "澎湖縣公共車船管理處",
        operator_en: "Penghu County Public Transit Management Office",
        source: "馬公第三漁港－潭門漁港－南滬港（南海之星），每日往返一班次，全程約 1 小時 30 分。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "09:00", "10:00", "10:40" ] },
          { calendar: "daily", direction: "reverse", times: [ "14:00", "15:00", "16:00" ] }
        ]
      },
      "magong_jiangjun_wangan_ferry" => {
        region: "penghu",
        operator: "光正遊覽交通",
        operator_en: "Kuang Cheng Transport",
        source: "馬公第三漁港－將軍南漁港－潭門漁港（光正陸號），每日往返一班次。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "09:00", "09:45", "10:20" ] },
          { calendar: "daily", direction: "reverse", times: [ "14:00", "14:45", "15:30" ] }
        ]
      },
      "magong_hujing_ferry" => {
        region: "penghu",
        operator: "虎井交通船",
        operator_en: "Hujing Ferry",
        source: "馬公第三漁港－虎井漁港，每日往返兩班次，航程約 20 分。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "09:00", "09:20" ] },
          { calendar: "daily", direction: "forward", times: [ "14:00", "14:20" ] },
          { calendar: "daily", direction: "reverse", times: [ "10:00", "10:20" ] },
          { calendar: "daily", direction: "reverse", times: [ "15:00", "15:20" ] }
        ]
      },
      "magong_tongpan_ferry" => {
        region: "penghu",
        operator: "桶盤交通船",
        operator_en: "Tongpan Ferry",
        source: "馬公第三漁港－桶盤漁港，每日往返兩班次，航程約 20 分。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "09:00", "09:20" ] },
          { calendar: "daily", direction: "forward", times: [ "14:00", "14:20" ] },
          { calendar: "daily", direction: "reverse", times: [ "10:00", "10:20" ] },
          { calendar: "daily", direction: "reverse", times: [ "15:00", "15:20" ] }
        ]
      },
      "magong_huayu_ferry" => {
        region: "penghu",
        operator: "望安鄉公所／花嶼社區發展協會",
        operator_en: "Wangan Township Office",
        source: "馬公第三漁港－花嶼漁港（八罩之星），週一、三、五往返一班次，航程約 40 分。#{NOTE}",
        trips: [
          { calendar: "weekday", direction: "forward", times: [ "09:00", "09:40" ] },
          { calendar: "weekday", direction: "reverse", times: [ "14:00", "14:40" ] }
        ]
      },
      "gikan_jibei_ferry" => {
        region: "penghu",
        operator: "白沙鄉公所",
        operator_en: "Baisha Township Office",
        source: "赤崁漁港－吉貝漁港（白沙之星），每日往返兩班次，航程約 20 分。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "09:00", "09:20" ] },
          { calendar: "daily", direction: "forward", times: [ "14:00", "14:20" ] },
          { calendar: "daily", direction: "reverse", times: [ "10:00", "10:20" ] },
          { calendar: "daily", direction: "reverse", times: [ "15:00", "15:20" ] }
        ]
      },
      "qitou_yuanbei_ferry" => {
        region: "penghu",
        operator: "員貝交通船",
        operator_en: "Yuanbei Ferry",
        source: "岐頭漁港－員貝漁港，每日往返兩班次，航程約 15 分。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "09:00", "09:15" ] },
          { calendar: "daily", direction: "forward", times: [ "14:00", "14:15" ] },
          { calendar: "daily", direction: "reverse", times: [ "10:00", "10:15" ] },
          { calendar: "daily", direction: "reverse", times: [ "15:00", "15:15" ] }
        ]
      },
      "qitou_niaoyu_ferry" => {
        region: "penghu",
        operator: "鳥嶼交通船",
        operator_en: "Niaoyu Ferry",
        source: "岐頭漁港－鳥嶼漁港，每日往返兩班次，航程約 20 分。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "09:00", "09:20" ] },
          { calendar: "daily", direction: "forward", times: [ "14:00", "14:20" ] },
          { calendar: "daily", direction: "reverse", times: [ "10:00", "10:20" ] },
          { calendar: "daily", direction: "reverse", times: [ "15:00", "15:20" ] }
        ]
      },
      "wangan_jiangjun_ferry" => {
        region: "penghu",
        operator: "望安鄉公所",
        operator_en: "Wangan Township Office",
        source: "潭門漁港－將軍南漁港，週一至五往返兩班次，航程約 15 分。#{NOTE}",
        trips: [
          { calendar: "weekday", direction: "forward", times: [ "09:00", "09:15" ] },
          { calendar: "weekday", direction: "forward", times: [ "14:00", "14:15" ] },
          { calendar: "weekday", direction: "reverse", times: [ "10:00", "10:15" ] },
          { calendar: "weekday", direction: "reverse", times: [ "15:00", "15:15" ] }
        ]
      },
      "jinmen_lieyu_ferry" => {
        region: "kinmen",
        operator: "浯江有限公司",
        operator_en: "Wujiang Co.",
        source: "水頭碼頭－九宮碼頭，日間約半小時一班、航程約 15–20 分。#{NOTE}",
        headways: [
          { calendar: "daily", direction: "both", start: "07:00", end: "22:00", every: 30, ride: [ 18 ] }
        ]
      },
      "nangan_beigang_ferry" => {
        region: "matsu",
        operator: "南北海運",
        operator_en: "South-North Shipping",
        source: "南竿福澳港－北竿白沙碼頭，日間約半小時一班、航程約 20 分。#{NOTE}",
        headways: [
          { calendar: "daily", direction: "both", start: "07:00", end: "18:00", every: 30, ride: [ 20 ] }
        ]
      },
      "nangan_juguang_ferry" => {
        region: "matsu",
        operator: "佶星航運",
        operator_en: "Jihsing Shipping",
        source: "南竿福澳港－西莒青帆碼頭－東莒猛澳碼頭（馬祖之星），每日往返三趟，全程約 1 小時。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "09:00", "09:50", "10:05" ] },
          { calendar: "daily", direction: "reverse", times: [ "14:00", "15:00", "15:15" ] }
        ]
      },
      "xiju_dongju_ferry" => {
        region: "matsu",
        operator: "莒光海運",
        operator_en: "Juguang Shipping",
        source: "西莒青帆碼頭－東莒猛澳碼頭，每日四趟，航程約 10 分。#{NOTE}",
        headways: [
          { calendar: "daily", direction: "both", start: "08:00", end: "16:00", every: 120, ride: [ 10 ] }
        ]
      },
      "nangan_dongyin_ferry" => {
        region: "matsu",
        operator: "新華航業",
        operator_en: "Hsin Hua Shipping",
        source: "南竿福澳港－東引中柱碼頭（臺馬輪），航程約 1 小時 30 分。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "09:00", "10:30" ] },
          { calendar: "daily", direction: "reverse", times: [ "13:00", "14:30" ] }
        ]
      },
      "donggang_baisha_ferry" => {
        region: "liuqiu",
        operator: "民營交通船",
        operator_en: "Private Ferry",
        source: "東港漁港－白沙尾漁港（民營），航程約 30 分。#{NOTE}",
        headways: [
          { calendar: "daily", direction: "both", start: "07:00", end: "17:30", every: 30, ride: [ 30 ] }
        ]
      },
      "yanpu_dafu_ferry" => {
        region: "liuqiu",
        operator: "大福琉球輪船",
        operator_en: "Dafu Liuqiu Shipping",
        source: "鹽埔漁港－大福漁港，航程約 30–40 分。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "09:00", "09:40" ] },
          { calendar: "daily", direction: "reverse", times: [ "14:00", "14:40" ] }
        ]
      },
      "houbihu_lanyu_ferry" => {
        region: "lanyu_green_island",
        operator: "大發輪船",
        operator_en: "Da Fa Shipping",
        source: "後壁湖漁港－蘭嶼開元港（恆星號），每年三月中旬至十月初開航，航程約 2 小時。#{NOTE}",
        trips: [
          { calendar: "daily", direction: "forward", times: [ "09:00", "11:00" ] },
          { calendar: "daily", direction: "reverse", times: [ "14:00", "16:00" ] }
        ]
      }
    }.freeze

    module_function

    def fetch(slug)
      ROUTES[slug.to_s]
    end

    def scheduled?(slug)
      ROUTES.key?(slug.to_s)
    end

    def operator(slug)
      fetch(slug)&.slice(:operator, :operator_en)
    end

    def region(slug)
      entry = fetch(slug)
      return nil unless entry

      key = entry[:region].to_s
      key = "other" unless REGIONS.key?(key)
      info = REGIONS.fetch(key)
      {
        region_id: key,
        region: info[:name],
        region_en: info[:name_en]
      }
    end
  end
end
