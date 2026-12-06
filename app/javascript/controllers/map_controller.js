// airport-mrt-colors-v3: commuter #0073B7, express #6A2C91, solid parallel tracks
import { Controller } from "@hotwired/stimulus"
import { VehicleCanvasLayer } from "transit/vehicle_canvas_layer"
import { YoubikeLayer } from "transit/youbike_layer"
import { TrafficLayer } from "transit/traffic_layer"
import { motionKind, easedProgress, speedKmh } from "transit/motion_profile"
import { buildChainage, longestTrackLine, nearestProjection, pointAtDistance } from "transit/track_chainage"

const LEAFLET_BOUNDS = [ [ 21.85, 118.15 ], [ 26.45, 122.25 ] ]
const VIEW_REGION_STORAGE_KEY = "map-view-region"
const MAP_CAMERA_STORAGE_KEY = "map-camera"
const MAP_LAYER_STATE_STORAGE_KEY = "map-layer-state"
const MAP_LOCALE_RELOAD_FLAG = "map-locale-reload"
const TRANSPORT_MODES = [ "rail", "bus", "ferry", "flight", "bike" ]
const VIEW_REGION_IDS = [ "north", "central", "south", "east" ]
const VIEW_REGIONS = {
  north: {
    bounds: [ [ 24.52, 120.88 ], [ 25.32, 122.02 ] ],
    systems: [ "taipei_metro", "new_taipei_metro", "taoyuan_metro" ],
    extraRouteIds: [
      "western_trunk_north", "neiwan_line", "liujia_line", "pingxi_line", "shenao_line",
      "taiwan_hsr",
      "maokong_gondola", "taoyuan_airport_skytrain", "wulai_trolley", "shenao_rail_bike"
    ]
  },
  central: {
    bounds: [ [ 23.55, 120.15 ], [ 24.72, 121.18 ] ],
    systems: [ "taichung_metro" ],
    extraRouteIds: [
      "mountain_line", "sea_line", "jiji_line", "chengzhui_line", "taichung_port_line",
      "taiwan_hsr",
      "huwei_sugar_railway", "xihu_sugar_tourist_railway",
      "sun_moon_ropeway", "shengxing_old_mountain_line"
    ]
  },
  south: {
    bounds: [ [ 21.88, 120.05 ], [ 23.62, 121.05 ] ],
    systems: [ "kaohsiung_metro" ],
    extraRouteIds: [
      "western_trunk_south", "pingtung_line", "south_link", "shalun_line",
      "taiwan_hsr",
      "qiaotou_sugar_railway", "suantou_sugar_railway", "wushulin_sugar_railway",
      "alishan_forest_railway", "eda_ropeway", "jianhushan_ropeway"
    ]
  },
  east: {
    bounds: [ [ 22.20, 121.12 ], [ 25.02, 122.05 ] ],
    systems: [],
    extraRouteIds: [
      "yilan_line", "beihui_line", "taidong_line", "south_link", "hualien_port_line",
      "guangfu_sugar_railway",
      "taipingshan_forest_railway"
    ]
  }
}
const VIEW_REGION_NEIGHBORS = {
  north: [ "central", "east" ],
  central: [ "north", "south" ],
  south: [ "central", "east" ],
  east: [ "north", "south" ]
}

const BASE_LAYERS = [ "bus", "train", "ferry" ]

const LAYER_COLORS = {
  bus: "#2563eb",
  train: "#dc2626",
  hsr: "#DB5325",
  ferry: "#0891b2",
  flight: "#7c3aed",
}

const MAX_SNAP_DISTANCE_METERS = 350
// Domestic flights follow the standard track learned from real flights
// (great-circle sketch only for routes not yet observed).
// Soft-follow keeps them on the airway; larger offsets stay as real deviations.
const FLIGHT_CORRIDOR_HARD_METERS = 8_000
const FLIGHT_CORRIDOR_SOFT_METERS = 28_000

const AIRPORT_MRT_COMMUTER_COLOR = "#0073B7"
const AIRPORT_MRT_BRAND_COLOR = "#6A2C91"
const EXPRESS_LINE_COLOR = AIRPORT_MRT_BRAND_COLOR
const AIRPORT_MRT_EXPRESS_STOP_REFS = new Set([ "A1", "A3", "A8", "A12", "A13", "A18", "A21" ])
const DANHAI_LRT_COLOR = "#ED6B46"
const DANHAI_SHARED_STATION_REFS = new Set(
  Array.from({ length: 9 }, (_, index) => `V${String(index + 1).padStart(2, "0")}`)
)
const DANHAI_LANHAI_STATION_ORDER = [ "V28", "V27", "V26" ]
const OUT_OF_STATION_MARKER_COLOR = "#737373"
// Class 2–4 connection strength: solid (passage) > dashed (fare discount) > dotted (named walk).
const TRANSFER_LINE_COLOR_PASSAGE = "#404040"
const TRANSFER_LINE_COLOR_FARE_DISCOUNT = "#737373"
const TRANSFER_LINE_COLOR_WALK = "#a3a3af"
const TRANSFER_LINE_WEIGHT_PASSAGE = 5
const TRANSFER_LINE_WEIGHT_FARE_DISCOUNT = 4
const TRANSFER_LINE_WEIGHT_WALK = 3
const PARALLEL_TRACK_HALF_GAP_PX = 6
const PARALLEL_TRACK_ROUTE_IDS = new Set([
  "airport_mrt",
  "airport_mrt_express",
  "danhai_lushan",
  "danhai_lanhai",
  "taoyuan_airport_skytrain"
])
const DANHAI_LAYER_IDS = new Set([ "danhai_lushan", "danhai_lanhai" ])
const DANHAI_SCHEDULE_ROUTE_ID = "danhai_lrt"
// Keep dual tracks on at most zooms; gap is screen-fixed so it stays readable when zoomed out.
const PARALLEL_TRACK_MIN_ZOOM = 10
// Schedule trips for express live under airport_mrt (trip_type=express).
// Danhai segment layers share trips under danhai_lrt.
const STATION_BOARD_ROUTE_ALIASES = {
  airport_mrt_express: [ "airport_mrt" ],
  airport_mrt: [ "airport_mrt" ],
  danhai_lushan: [ DANHAI_SCHEDULE_ROUTE_ID ],
  danhai_lanhai: [ DANHAI_SCHEDULE_ROUTE_ID ]
}
const VEHICLE_ROUTE_ALIASES = {
  danhai_lushan: [ DANHAI_SCHEDULE_ROUTE_ID ],
  danhai_lanhai: [ DANHAI_SCHEDULE_ROUTE_ID ]
}
const BUS_BAND_GAP_PX = 5
const BUS_BAND_MIN_ZOOM = 12
const BUS_DIRECTION_HALF_GAP_PX = 5
// A screen-fixed gap is tens of metres once zoomed out, which swings a line
// off a narrow deck (中山橋) and across the river. Keep the shift on the road.
const BUS_OFFSET_MAX_METERS = 16
// Leaflet drops vertices closer than this many pixels. A roundabout then
// collapses into a triangle once it is small on screen, so route lines keep
// every vertex.
const ROUTE_LINE_SMOOTH_FACTOR = 0
// Points this close to one circle are a roundabout. Offset changes the radius
// only; a smaller ring has to stay that circle.
const ROUNDABOUT_FIT_METERS = 2
const ROUNDABOUT_MIN_RADIUS_METERS = 18
const ROUNDABOUT_MAX_RADIUS_METERS = 120
const ROUNDABOUT_MIN_SWEEP_DEG = 70
// Trips in the busier direction (weekday or today’s 例假日 schedule): few trips
// wash toward the basemap (淺), many keep the operator colour (實). Log scale.
const BUS_FREQUENCY_FAINT_TRIPS = 4
const BUS_FREQUENCY_FULL_TRIPS = 64
// Cap wash so sparse lines (e.g. 棕21's 4 weekday trips) stay readable on the basemap.
const BUS_FREQUENCY_MAX_FADE = 0.55
// Canvas ignores CSS drop-shadow on path.route-line--pale; draw a dark underlay instead.
// Frequency wash ≥ this fade (≈ ≤12 weekday trips) always gets a rim — mid greens
// like 三重客運 #16A34A stay under the brightness gate even when heavily washed.
// Keep EXTRA_WEIGHT hairline-thin: the rim should read as an edge, not a casing.
const BUS_PALE_OUTLINE_COLOR = "#111827"
const BUS_PALE_OUTLINE_EXTRA_WEIGHT = 1.5
const BUS_PALE_OUTLINE_MIN_FADE = 0.3
const BUS_PALE_OUTLINE_OPACITY = 0.7
// Joint routes: solid colour_1 under dashed colour_2. Canvas has no dashOffset,
// so the second ink must sit opaque on top rather than share a zebra offset.
const BUS_JOINT_DASH = "14 11"
const BUS_OVERLAP_METERS = 40
const BUS_CLICK_HIT_METERS = 35
const BUS_BAND_PEER_SAMPLE = 14
const BUS_ARROW_MIN_ZOOM = 14
const BUS_ARROW_EDGE_PAD_M = 40
const BUS_ARROW_BASE_SPACING_M = 200
// One-way loops / single-direction corridors need arrows the whole way;
// keep those sparse so a circulator does not look like a zipper.
const BUS_ARROW_LONG_RUN_M = 450
const BUS_ARROW_LONG_SPACING_M = 950
const BUS_ARROW_VERY_LONG_RUN_M = 1800
const BUS_ARROW_VERY_LONG_SPACING_M = 1500
// Freeway / tunnel / system-interchange ramps: long one-way stretches with no
// nearby stops. Direction is obvious — suppress arrows entirely.
const BUS_ARROW_HIGHWAY_RUN_M = 700
const BUS_ARROW_HIGHWAY_STOP_GAP_M = 350
// Opposite direction within this distance counts as the same street.
const BUS_ARROW_SHARED_M = 35
// Dual carriageways / tunnel bores sit farther apart but still face each other —
// treat antiparallel opposite runs in this band as shared (no arrows).
const BUS_ARROW_CORRIDOR_M = 200
const BUS_ARROW_ANTIPARALLEL_DEG = 45
// The line passing its own path again (out-and-back spur, figure 8).
const BUS_ARROW_SELF_OVERLAP_M = 20
const BUS_ARROW_SELF_GAP_M = 150
const BUS_ARROW_SAMPLE_M = 30
const BUS_ARROW_MIN_RUN_M = 30
const BUS_ARROW_INDEX_CELL_M = 50
// Corridors where travel direction is already obvious — no arrows.
// [minLon, minLat, maxLon, maxLat]
const BUS_ARROW_SUPPRESS_BOXES = [
  // 建國高架（建國南北路 elevated, roughly 和平–圓山）
  [ 121.5355, 25.0250, 121.5398, 25.0760 ],
  // 公車專用道（臺北市主要幹道）
  [ 121.5320, 25.0420, 121.5348, 25.0685 ], // 松江路
  [ 121.5100, 25.0512, 121.5660, 25.0538 ], // 南京東／西路
  [ 121.5100, 25.0612, 121.5660, 25.0638 ], // 民權東／西路
  [ 121.5145, 25.0368, 121.5660, 25.0390 ], // 仁愛路
  [ 121.5145, 25.0322, 121.5660, 25.0348 ], // 信義路
  [ 121.5120, 25.0480, 121.5155, 25.0760 ], // 重慶北路
  [ 121.5070, 25.0315, 121.5105, 25.0455 ], // 中華路
  [ 121.5280, 25.0195, 121.5345, 25.0430 ], // 新生南路
  [ 121.5480, 25.0325, 121.5508, 25.0530 ], // 敦化南路（南向專用道）
  [ 121.5220, 25.0065, 121.5425, 25.0335 ]  // 羅斯福路
]
const LAYER_LOAD_CONCURRENCY = 6
const BUS_BULK_LOAD_CONCURRENCY = 8
const BUS_BULK_DEFER_THRESHOLD = 8
const BUS_BULK_FIT_BOUNDS_MAX = 24
const BUS_BULK_IMMEDIATE_LOAD = 64
const BUS_IDLE_BATCH = 16
const BUS_IDLE_DELAY_MS = 0
const BUS_PREFETCH_AHEAD = BUS_IDLE_BATCH * 2
const GEOJSON_FETCH_RETRIES = 3
const GEOJSON_RETRY_BASE_MS = 500
const BUS_SHARE_ROUTE_CAP = 24
const BUS_OVERLAP_PEER_LIMIT = 36
const PREFETCH_NEIGHBOR_ROUTE_LIMIT = 8
const VEHICLE_MIN_ZOOM = 5
const VEHICLE_TAG_ZOOM = 10
const STATION_LABEL_MIN_ZOOM = 14
// Zoomed further out than this, station dots, transfer ovals and the
// transfer connection lines are hidden: only the route lines remain.
const STATION_MARKER_MIN_ZOOM = 11
// Bus poles are dense; keep them off until street-level zoom (same band as
// full station-name labels). Focused bus route pages still show every stop.
const BUS_STOP_MARKER_MIN_ZOOM = 14
const STATION_LABEL_PRIORITY_ZOOM = 12
// Bidirectional same-name stops (opposite kerbs): labels sit on the outer
// sides of the road so collision alone does not hide the twin — merge them
// into one midpoint label until zoomed in enough to read both poles.
const STATION_LABEL_PAIR_MERGE_PX = 56
const STATION_LABEL_PAIR_MERGE_METERS = 75
const STATION_LABEL_PAIR_KEEP_BOTH_ZOOM = 18
const CARTO_LIGHT_BASEMAP_URL = "https://{s}.basemaps.cartocdn.com/light_nolabels/{z}/{x}/{y}{r}.png"
const CARTO_DARK_BASEMAP_URL = "https://{s}.basemaps.cartocdn.com/dark_nolabels/{z}/{x}/{y}{r}.png"
const ESRI_SAT_BASEMAP_URL = "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}"
const NLSC_BASEMAP_URL = "https://wmts.nlsc.gov.tw/wmts/EMAP/default/GoogleMapsCompatible/{z}/{y}/{x}"
const GOOGLE_MUTANT_URL = "https://unpkg.com/leaflet.gridlayer.googlemutant@0.16.0/dist/Leaflet.GoogleMutant.js"
const GOOGLE_DEFAULTED_STORAGE_KEY = "map-basemap-google-defaulted"
const CARTO_BASEMAP_ATTRIBUTION = '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> &copy; <a href="https://carto.com/">CARTO</a>'
const ESRI_SAT_BASEMAP_ATTRIBUTION = "Tiles &copy; Esri &mdash; Source: Esri, Maxar, Earthstar Geographics"
const NLSC_BASEMAP_ATTRIBUTION_NAMES = { zh: "內政部國土測繪中心", en: "National Land Surveying and Mapping Center" }
const BASEMAP_MODE_STORAGE_KEY = "map-basemap-style"
const LEGACY_BASEMAP_MODE_STORAGE_KEY = "map-basemap"
const LEGACY_NLSC_ENABLED_STORAGE_KEY = "map-nlsc-enabled"
const RIDE_STAMP_STORAGE_KEY = "map-ride-stamps"
const LIVE_OVERLAY_WINDOW_MS = 15 * 60 * 1000
const STATION_BOARD_MINUTES = 60
const TAIPEI_OFFSET_MS = 8 * 60 * 60 * 1000
const BOARD_PERIODS = [
  { id: "upcoming", from: null, until: null },
  { id: "morning", from: 9 * 60, until: 12 * 60, jump: 9 * 60 },
  { id: "midday", from: 12 * 60, until: 15 * 60, jump: 12 * 60 },
  { id: "afternoon", from: 15 * 60, until: 18 * 60, jump: 15 * 60 },
  { id: "evening", from: 18 * 60, until: 21 * 60, jump: 18 * 60 },
  { id: "night", from: 21 * 60, until: 24 * 60, jump: 21 * 60 }
]
const SCHEDULE_FETCH_CHUNK = 8
const SCHEDULE_FETCH_RETRY_MS = 15_000
const ALERT_REFRESH_MS = 10 * 60 * 1000
// The server answers `stale: true` while TDX is failing; poll slower until it recovers.
const LIVE_STALE_BACKOFF_MS = 2 * 60 * 1000
const LIVE_STALE_REFRESH_MS = 5000
const RIDE_STAMP_MIN_KM = 1
const GROUP_VIEW_REFRESH_MS = 1500
const GROUP_VIEW_MAX_ZOOM = 14
const HOP_CHAINAGE_MAX_OFFSET_KM = 0.4
const SKYTRAIN_NORTH_STATION_ORDER = [ "ST1N", "ST2N" ]
const SKYTRAIN_SOUTH_STATION_ORDER = [ "ST1S", "ST2S" ]
const TRA_BRANCH_ROUTE_IDS = new Set([
  "neiwan_line",
  "liujia_line",
  "jiji_line",
  "pingxi_line",
  "chengzhui_line",
  "shalun_line",
  "shenao_line",
  "hualien_port_line",
  "taichung_port_line"
])
const TRA_BRANCH_ROUTE_PRIORITY = {
  neiwan_line: 1,
  liujia_line: 2,
  jiji_line: 1,
  pingxi_line: 1,
  chengzhui_line: 1,
  shalun_line: 1,
  shenao_line: 1,
  hualien_port_line: 1
}
// Branch origin stations stay on the branch layer even when the parent line is visible.
const TRA_BRANCH_JUNCTION_REFS = {
  neiwan_line: [ "1210" ],
  liujia_line: [ "1193" ],
  pingxi_line: [ "7330" ],
  chengzhui_line: [ "3350", "2260" ],
  pingtung_line: [ "4400" ],
  shalun_line: [ "4270" ],
  shenao_line: [ "7360" ],
  hualien_port_line: [ "7010" ]
}
// Main-line origin stations stay on their line layer when a connecting line is visible.
const TRA_LINE_ORIGIN_REFS = {
  pingtung_line: [ "4400" ],
  south_link: [ "5130" ],
  beihui_line: [ "7000" ],
  taidong_line: [ "6000" ],
  yilan_line: [ "920" ],
  shenao_line: [ "7360" ],
  neiwan_line: [ "1210" ],
  mountain_line: [ "1250" ],
  sea_line: [ "1250" ],
  chengzhui_line: [ "3350" ],
  western_trunk_south: [ "3360" ]
}
// Main-line stations that meet a branch at the same ref.
const TRA_MAIN_LINE_JUNCTION_REFS = {
  mountain_line: [ "3350" ],
  sea_line: [ "2260" ],
  western_trunk_south: [ "4400" ]
}
// Main-line terminal stations stay on their line layer when a connecting line is visible.
const TRA_LINE_FINISH_REFS = {
  beihui_line: [ "7130" ],
  yilan_line: [ "7120" ],
  mountain_line: [ "3360" ],
  sea_line: [ "3360" ],
  chengzhui_line: [ "2260" ],
  western_trunk_north: [ "1250" ],
  western_trunk_south: [ "4400" ]
}

const TRA_BRAND_COLOR = "#004B87"

const METRO_SYSTEM_IDS = [
  "taipei_metro",
  "new_taipei_metro",
  "taoyuan_metro",
  "taichung_metro",
  "kaohsiung_metro"
]

export default class extends Controller {
  static values = {
    initialRouteId: String,
    autoDefaultLayers: { type: Boolean, default: false },
    pageMode: { type: String, default: "lookup" },
    transportMode: { type: String, default: "rail" },
    routesManifestUrl: { type: String, default: "/geojson/routes.json" },
    busManifestUrl: { type: String, default: "/geojson/bus/manifest.json" },
    metroDepotsUrl: { type: String, default: "/geojson/metro_depots.json" },
    busDepotsUrl: { type: String, default: "/geojson/bus_depots.json" },
    outOfStationTransfersUrl: { type: String, default: "/geojson/out_of_station_transfers.json" },
    cartoApiKey: { type: String, default: "" },
    googleMapsApiKey: { type: String, default: "" },
    taoyuanTrunkNames: { type: Object, default: {} },
    taipeiTrunkFormer: { type: Object, default: {} },
    // True when Taiwan calendar marks today as a day off (週末／國定假日／補假).
    busFrequencyHoliday: { type: Boolean, default: false },
    youbikeUrl: { type: String, default: "/api/youbike_stations" },
    youbikeLabels: { type: Object, default: {} },
    trafficShapesUrl: { type: String, default: "/api/traffic/shapes" },
    trafficLiveUrl: { type: String, default: "/api/traffic/live" },
    trafficRoadsUrl: { type: String, default: "/api/traffic/roads" },
    trafficLabels: { type: Object, default: {} },
    bikeShareCatalog: { type: Object, default: {} }
  }

  static targets = [
    "map",
    "layerCheckbox",
    "layersPanel",
    "layersSidebar",
    "layerSearchInput",
    "layerSearchItem",
    "layerSearchGroup",
    "layerSearchEmpty",
    "layerSearchClear",
    "stopSearch",
    "stopSearchList",
    "itineraryPlanner",
    "itineraryStops",
    "itineraryDepart",
    "itineraryMode",
    "itineraryAllowTaxi",
    "itineraryPlanButton",
    "itineraryStatus",
    "itineraryResults",
    "itineraryTrip",
    "itineraryViaTemplate",
    "itineraryViaAdd",
    "categoryChip",
    "pageModeChip",
    "transportModeChip",
    "railCategoryChips",
    "busFilters",
    "busFilter",
    "bikeSidebar",
    "youbikeDisplayChip",
    "youbikeStatus",
    "youbikeSearchInput",
    "youbikeSearchResults",
    "busRouteBucket",
    "routeBrowser",
    "routeResults",
    "routeStopsPanel",
    "routeStopsPath",
    "routeStopsTitle",
    "routeStopsMeta",
    "routeStopsList",
    "routeStopsEmpty",
    "basemapSelect",
    "regionSwitcher",
    "regionChip",
    "routeGroupCheckbox",
    "cancelRouteDisplay",
    "routeViewTab",
    "routeMapSection",
    "routeOfficialPanel",
    "routeOfficialLink",
    "routeOfficialImage",
    "routeOfficialSchematic",
    "routeOfficialEmpty",
    "routeOfficialSource",
    "routeStopsSection",
    "routeDetailsPanel"
  ]

  connect() {
    if (this.map) return

    this.initNonce = (this.initNonce || 0) + 1

    this.onSplitResize = () => this.invalidateMapSize()
    window.addEventListener("map-split:resize", this.onSplitResize)

    this.layerGroups = {}
    this.layerVisible = this.trackedLayerVisibility()
    this.layerLoadGeneration = {}
    this.geoJSONCache = {}
    this.geoJSONDataByUrl = {}
    this.routesManifest = {}
    this.lineColorsByPrefix = {}
    this.routesByLineRef = {}
    this.routeTracksByRouteId = {}
    this.vehicleTracksByRouteId = {}
    this.routeChainage = {}
    this.hopChainage = {}
    this.stationKmCache?.clear()
    this.outOfStationTransfers = []
    this.outOfStationEndpointKeys = new Set()
    this.transferKindByEndpointKey = new Map()
    this.metroDepots = []
    this.busDepots = []
    this.busStopIndexCache = {}
    this.stationCoordinatesByKey = {}
    this.stationNameByKey = {}
    this.selectedRouteId = null
    this.routeViewMode = "map"
    this.stationCoordsByRouteRef = {}
    this.stationLabelEntries = new Map()
    this.mapReady = false
    this.booting = true
    this.bootTasks = []
    this.themeObserver = null
    this.activeCategory = null
    this.transportMode = "rail"
    this.transportModeSwitching = false
    this.basemapStyle = this.readBasemapStyle()
    this.onGoogleAuthFailure = () => this.fallbackFromGoogleBasemap()
    document.addEventListener("google-maps:auth-failure", this.onGoogleAuthFailure)
    this.simulationAt = null
    this.simulationPlaying = false
    this.simulationSpeed = 1
    this.vehicleRefreshTimer = null
    this.vehicleFetchController = null
    this.vehicleRequestSeq = 0
    this.vehicleGroup = null
    this.vehicleMarkersById = {}
    this.vehicleRefreshImmediate = false
    this.followedVehicleKey = null
    this.followedMarker = null
    this.followedSoftId = null
    this.followedTrainNumber = null
    this.followedRouteId = null
    this.followedDirection = null
    this.followedDestination = null
    this.followLastLatLng = null
    this.followCameraLocked = false
    this.followMissed = false
    this.followBarEl = null
    this.followHandoff = null
    this.followHandoffKey = null
    this.followHandoffDecision = null
    this.pendingFollowTripId = null
    this.pendingFollowTrainNumber = null
    this.pendingFollowRouteId = null
    this.pendingFollowDestination = null
    this.pendingFollowMinutes = null
    this.onFollowMapDrag = null
    this.scheduleSnapshots = {}
    this.scheduleDate = null
    this.scheduleFetchController = null
    this.scheduleFetchDate = null
    this.scheduleInflight = new Map()
    this.scheduleRetryAfter = new Map()
    this.stationBoardFetchController = null
    this.stationBoardFetchControllers = new Map()
    this.stationBoardRefreshTimer = null
    this.stationBoardDate = null
    this.stationBoardMinutes = null
    this.stationBoardPeriod = "upcoming"
    this.serverVehicles = []
    this.liveOverlayByKey = {}
    this.routeChainage = {}
    this.hopChainage = {}
    this.vehicleCanvas = null
    this.streetViewPickMode = false
    this.streetViewPanelEl = null
    this.streetViewPanorama = null
    this.streetViewMarker = null
    this.streetViewRequest = 0
    this.rideTracker = null
    this.groupView = false
    this._groupViewAt = 0
    this.shareTimer = null
    this.pendingShare = null
    this.applyingShare = false
    this.suppressShareUrl = false
    this.busLoadQueue = []
    this.busLoadPumping = false
    this.bulkLayerLoadActive = false
    this.viewRegion = this.readViewRegion()
    this.regionSwitching = false
    this.syncRegionChips()
    this.alertBannerEl = null
    this.exploreToolsEl = null
    this.stationBoardEl = null
    this.youbikeSearchTimer = null
    this.youbikeSearchAbort = null
    this.dismissedAlertIds = new Set()
    this.setLayerControlsDisabled(true)
    this.syncMobileSidebarAria(false)
    this.element.classList.add("is-booting")
    this.element.setAttribute("aria-busy", "true")
    this.onCollapsibleOpened = (event) => this.handleCollapsibleOpened(event)
    this.element.addEventListener("ruby-ui--collapsible:opened", this.onCollapsibleOpened)
    this.onRoutePreviewClick = (event) => this.handleRoutePreviewClick(event)
    // Capture phase: Leaflet popups stop click propagation before it bubbles here.
    this.element.addEventListener("click", this.onRoutePreviewClick, true)
    this.startBootTask("leaflet", this.t("boot.leaflet"))
    this.waitForLeaflet(0)
    this.initializeCategoryFilter()
    this.onSimulationTime = (event) => this.handleSimulationTime(event)
    this.onSimulationSpeed = (event) => this.handleSimulationSpeed(event)
    window.addEventListener("map:simulation-time", this.onSimulationTime)
    window.addEventListener("map:simulation-speed", this.onSimulationSpeed)
  }

  disconnect() {
    this.initNonce = (this.initNonce || 0) + 1
    if (this.bootWatchdog) {
      clearTimeout(this.bootWatchdog)
      this.bootWatchdog = null
    }
    if (this.onCollapsibleOpened) {
      this.element.removeEventListener("ruby-ui--collapsible:opened", this.onCollapsibleOpened)
    }
    if (this.onRoutePreviewClick) this.element.removeEventListener("click", this.onRoutePreviewClick, true)
    if (this.map && this.onStationCanvasClick) {
      this.map.getContainer().removeEventListener("click", this.onStationCanvasClick, true)
    }
    if (this.routeArrivalsTimer) clearInterval(this.routeArrivalsTimer)
    this.stopRouteDrawing({ cancel: true })
    this.youbike?.destroy()
    this.youbike = null
    this.traffic?.destroy()
    this.traffic = null
    if (this.onVisibilityChange) document.removeEventListener("visibilitychange", this.onVisibilityChange)
    if (this.onSplitResize) window.removeEventListener("map-split:resize", this.onSplitResize)
    if (this.resizeHandler) window.removeEventListener("resize", this.resizeHandler)
    if (this.parallelTracksRefreshTimer) clearTimeout(this.parallelTracksRefreshTimer)
    if (this.busArrowRefreshTimer) clearTimeout(this.busArrowRefreshTimer)
    if (this.map && this.refreshParallelTracksOnZoom) {
      this.map.off("zoomend", this.refreshParallelTracksOnZoom)
    }
    if (this.map && this.refreshBusArrowsOnZoom) {
      this.map.off("zoomend", this.refreshBusArrowsOnZoom)
    }
    if (this.map && this.syncStationMarkerZoom) this.map.off("zoomend", this.syncStationMarkerZoom)
    if (this.map && this.refreshStationLabelsOnView) {
      this.map.off("zoomend", this.refreshStationLabelsOnView)
      this.map.off("moveend", this.refreshStationLabelsOnView)
    }
    if (this.onThemeChanged) window.removeEventListener("theme:changed", this.onThemeChanged)
    if (this.onGoogleAuthFailure) document.removeEventListener("google-maps:auth-failure", this.onGoogleAuthFailure)
    if (this.onSimulationTime) window.removeEventListener("map:simulation-time", this.onSimulationTime)
    if (this.onSimulationSpeed) window.removeEventListener("map:simulation-speed", this.onSimulationSpeed)
    if (this.vehicleRefreshTimer) clearTimeout(this.vehicleRefreshTimer)
    if (this.stationLabelRefreshTimer) clearTimeout(this.stationLabelRefreshTimer)
    if (this.vehicleFetchController) this.vehicleFetchController.abort()
    if (this.scheduleFetchController) this.scheduleFetchController.abort()
    this.scheduleFetchDate = null
    this.scheduleInflight = new Map()
    if (this.stationBoardFetchController) this.stationBoardFetchController.abort()
    if (this.stationBoardFetchControllers) {
      this.stationBoardFetchControllers.forEach((controller) => controller.abort())
      this.stationBoardFetchControllers.clear()
    }
    if (this.stationBoardRefreshTimer) clearTimeout(this.stationBoardRefreshTimer)
    if (this.stopSearchTimer) clearTimeout(this.stopSearchTimer)
    this.stopSearchAbort?.abort()
    this.itineraryAbort?.abort()
    if (this.itinerarySuggestTimer) clearTimeout(this.itinerarySuggestTimer)
    this.endItineraryMapPick({ silent: true })
    this.stopItineraryStopDrag()
    if (this.onCameraMoveEnd) this.map?.off("moveend", this.onCameraMoveEnd)
    clearTimeout(this.cameraPersistTimer)
    if (this.onTurboBeforeVisit) document.removeEventListener("turbo:before-visit", this.onTurboBeforeVisit)
    if (this.onItineraryStopZoom) this.map?.off("zoomend", this.onItineraryStopZoom)
    this.onItineraryStopZoom = null
    this.itineraryLayer?.remove()
    this.stopVehicleAnimationLoop()
    this.stopFollowingVehicle({ silent: true })
    this.vehicleCanvas?.remove()
    this.vehicleCanvas = null
    if (this.alertRefreshTimer) clearInterval(this.alertRefreshTimer)
    this.alertRefreshTimer = null
    this.rideTracker = null
    this.alertBannerEl?.remove()
    this.exploreToolsEl?.remove()
    this.stationBoardEl?.remove()
    this.closeStreetView({ silent: true })
    this.setStreetViewPickMode(false)
    this.streetViewPanelEl?.remove()
    this.streetViewPanelEl = null
    if (this.shareTimer) clearTimeout(this.shareTimer)
    this.cancelBusLayerLoadQueue()
    this.busLoadPumping = false
    if (this.map && this.refreshVehiclesOnView) {
      this.map.off("zoomend", this.refreshVehiclesOnView)
      this.map.off("moveend", this.refreshVehiclesOnView)
    }
    if (this.map && this.onFollowMapDrag) {
      this.map.off("dragstart", this.onFollowMapDrag)
      this.onFollowMapDrag = null
    }
    if (this.map && this.onMobileMapDrag) {
      this.map.off("dragstart", this.onMobileMapDrag)
      this.onMobileMapDrag = null
    }
    this.resetMobileSheetOffset?.()
    this.followBarEl?.remove()
    this.followBarEl = null
    this.element?.classList.remove("map-split-layout--layers-open")
    document.body.classList.remove("overflow-hidden")
    this.themeObserver?.disconnect()
    this.themeObserver = null
    if (this.onPersistBeforeReload) {
      window.removeEventListener("map:persist-before-reload", this.onPersistBeforeReload)
      this.onPersistBeforeReload = null
    }
    // Capture camera / layers before the map is torn down so a hard refresh
    // (or locale toggle reload) can restore them.
    this.persistMapCamera()
    this.persistLayerState()
    this.map?.remove()
    this.map = null
    this.mapReady = false
    this.booting = false
    this.bootTasks = []
    this.tileLayer = null
    this.googleLayer = null
    this.layerGroups = {}
    this.layerVisible = this.trackedLayerVisibility()
    this.layerLoadGeneration = {}
    this.geoJSONCache = {}
    this.geoJSONDataByUrl = {}
    this.routesManifest = {}
    this.lineColorsByPrefix = {}
    this.routesByLineRef = {}
    this.routeTracksByRouteId = {}
    this.vehicleTracksByRouteId = {}
    this.routeChainage = {}
    this.hopChainage = {}
    this.stationKmCache?.clear()
    this.outOfStationTransfers = []
    this.outOfStationEndpointKeys = new Set()
    this.transferKindByEndpointKey = new Map()
    this.metroDepots = []
    this.busDepots = []
    this.busStopIndexCache = {}
    this.stationCoordinatesByKey = {}
    this.stationNameByKey = {}
    this.stationLabelEntries = new Map()
    this.stationLabelGroup = null
    this.vehicleGroup = null
    this.vehicleMarkersById = {}
    this.busArrowGroup = null
    this.simulationAt = null
    this.simulationPlaying = false
    this.simulationSpeed = 1
    this.followedVehicleKey = null
    this.followedMarker = null
    this.followedSoftId = null
    this.followedTrainNumber = null
    this.followedRouteId = null
    this.followedDirection = null
    this.followedDestination = null
    this.followLastLatLng = null
    this.followCameraLocked = false
    this.followMissed = false
  }

  t(key, vars = {}) {
    const parts = String(key).split(".")
    let value = window.MAP_I18N

    for (const part of parts) {
      value = value?.[part]
      if (value == null) return key
    }

    if (typeof value !== "string") return key

    return value.replace(/%\{(\w+)\}/g, (_, name) => {
      const replacement = vars[name]
      return replacement == null ? "" : String(replacement)
    })
  }

  isEnglishLocale() {
    const locale = document.documentElement.dataset.locale || document.documentElement.lang || ""
    return locale === "en" || locale.startsWith("en")
  }

  localizedName(zh, en) {
    if (this.isEnglishLocale() && en) return en
    return zh || en || ""
  }

  routeDisplayName(route) {
    let name = this.localizedName(route?.name, route?.name_en || route?.nameEn)

    if (route?.city_id === "Taoyuan") {
      const note = this.taoyuanTrunkName(route?.ref)
      if (note && !String(name || "").includes(note)) {
        const base = name || route.ref || ""
        name = base ? `${base}（${note}）` : note
      }
    }

    const trunkNote = this.taipeiTrunkFormerNote(route?.ref)
    if (trunkNote && !String(name || "").includes(trunkNote)) {
      const base = name || route.ref || ""
      name = base ? `${base}（${trunkNote}）` : trunkNote
    }

    return name
  }

  taoyuanTrunkName(ref) {
    const payload = this.hasTaoyuanTrunkNamesValue ? this.taoyuanTrunkNamesValue : null
    const names = payload?.names
    if (!names) return ""

    const text = String(ref || "").trim()
    if (!text || (payload.exceptions || []).includes(text)) return ""
    if (names[text]) return names[text]

    const base = text.match(/^\d+/)?.[0]
    if (!base || base === text) return ""
    return names[base] || ""
  }

  taipeiTrunkFormerNote(ref) {
    const payload = this.hasTaipeiTrunkFormerValue ? this.taipeiTrunkFormerValue : null
    const formerMap = payload?.former
    if (!formerMap) return ""

    const text = String(ref || "").replace(/（[^）]*）|\([^)]*\)$/u, "").trim()
    const former = formerMap[text]
    if (!former) return ""
    return /^\d+$/.test(former) ? `原${former}路` : `原${former}`
  }

  featureDisplayName(feature) {
    const properties = feature?.properties || {}
    const name = this.localizedName(properties.name || "", properties.name_en)
    if (this.isDisplayableStationName(name)) return name

    const ref = String(properties.ref || "").trim()
    return this.isDisplayableStationName(ref) ? ref : ""
  }

  isDisplayableStationName(value) {
    const name = String(value || "").trim()
    return Boolean(name) && !name.includes(";")
  }

  stationDisplayName(station) {
    return this.localizedName(station?.name, station?.nameEn || station?.name_en)
  }

  waitForLeaflet(attempts) {
    if (window.L) {
      this.initMap()
      return
    }

    if (attempts > 60) {
      this.finishBootTask("leaflet", "error")
      this.completeBoot({ failed: true })
      this.element.innerHTML = "<p style=\"padding:1rem;font-family:sans-serif\">Map failed to load. Hard-refresh the page.</p>"
      return
    }

    setTimeout(() => this.waitForLeaflet(attempts + 1), 50)
  }

  async initMap() {
    this.startBootTask("leaflet", this.t("boot.leaflet"))

    const L = window.L
    const mapElement = this.hasMapTarget ? this.mapTarget : this.element

    // System tests assert SVG path/className selectors; Canvas paints vectors
    // without those DOM nodes. Keep Canvas in production for bus-layer scale.
    const preferCanvas = document.querySelector('meta[name="rails-env"]')?.content !== "test"
    this.map = L.map(mapElement, {
      preferCanvas,
      zoomControl: true,
      scrollWheelZoom: true,
      dragging: true,
      touchZoom: true,
      zoomAnimation: true,
      markerZoomAnimation: false,
      fadeAnimation: false,
      // Integer zoom levels feel more predictable than continuous fractional zoom.
      zoomSnap: 1,
      zoomDelta: 1,
      wheelPxPerZoomLevel: 80,
      wheelDebounceTime: 40
    })
    this.itineraryLayer = L.layerGroup().addTo(this.map)

    this.tileLayer = L.tileLayer(this.primaryBasemapUrl(), {
      ...this.primaryBasemapOptions(),
      updateWhenZooming: true,
      keepBuffer: 2
    }).addTo(this.map)
    this.applyBasemap()
    this.syncPrimaryBasemapClass()
    this.finishBootTask("leaflet")

    this.watchThemeChanges()
    this.syncBasemapSelect()

    this.onThemeChanged = () => this.applyThemeBasemap()
    window.addEventListener("theme:changed", this.onThemeChanged)

    this.startBootTask("manifest", this.t("boot.manifest"))
    this.startBootTask("transfers", this.t("boot.transfers"))
    this.startBootTask("depots", this.t("boot.depots"))

    await Promise.all([
      this.loadRoutesManifest().then(() => this.finishBootTask("manifest"), () => this.finishBootTask("manifest", "error")),
      this.loadOutOfStationTransfers().then(() => this.finishBootTask("transfers"), () => this.finishBootTask("transfers", "error")),
      Promise.all([ this.loadMetroDepots(), this.loadBusDepots() ]).then(
        () => this.finishBootTask("depots"),
        () => this.finishBootTask("depots", "error")
      )
    ])
    if (!this.map) {
      this.completeBoot({ failed: true })
      return
    }

    const transferPane = this.map.createPane("outOfStationTransfers")
    transferPane.style.zIndex = 640
    transferPane.style.pointerEvents = "none"
    this.outOfStationTransferPane = "outOfStationTransfers"

    const expressPane = this.map.createPane("expressRoutes")
    expressPane.style.zIndex = 610
    expressPane.style.pointerEvents = "none"
    this.expressRoutePane = "expressRoutes"

    const commuterPane = this.map.createPane("commuterRoutes")
    commuterPane.style.zIndex = 630
    commuterPane.style.pointerEvents = "none"
    this.commuterRoutePane = "commuterRoutes"

    const stationPane = this.map.createPane("stationMarkers")
    stationPane.style.zIndex = 650
    stationPane.style.pointerEvents = "none"
    this.stationMarkerPane = "stationMarkers"

    const busStopPane = this.map.createPane("busStopMarkers")
    busStopPane.style.zIndex = 651
    busStopPane.style.pointerEvents = "none"
    this.busStopMarkerPane = "busStopMarkers"
    // Canvas-rendered stops sit in an inert pane, so their clicks would land on
    // the route-line canvas below; hit-test them before Leaflet sees the click.
    this.onStationCanvasClick = (event) => this.handleStationCanvasClick(event)
    this.map.getContainer().addEventListener("click", this.onStationCanvasClick, true)

    const stationLabelPane = this.map.createPane("stationLabels")
    stationLabelPane.style.zIndex = 660
    stationLabelPane.style.pointerEvents = "none"
    this.stationLabelPane = "stationLabels"

    this.outOfStationTransferGroup = L.featureGroup().addTo(this.map)
    this.crossSystemInStationTransferGroup = L.featureGroup().addTo(this.map)
    this.inStationTransferGroup = L.featureGroup().addTo(this.map)
    this.metroDepotGroup = L.featureGroup().addTo(this.map)
    this.busDepotGroup = L.featureGroup().addTo(this.map)
    this.stationLabelGroup = L.layerGroup().addTo(this.map)

    const busArrowPane = this.map.createPane("busArrows")
    busArrowPane.style.zIndex = 455
    busArrowPane.style.pointerEvents = "none"
    this.busArrowGroup = L.layerGroup({ pane: "busArrows" }).addTo(this.map)

    const vehiclePane = this.map.createPane("vehicles")
    vehiclePane.style.zIndex = 700
    // Pane itself must not steal clicks; only drawn vehicles are hit-tested in JS.
    vehiclePane.style.pointerEvents = "none"
    this.vehicleGroup = L.layerGroup({ pane: "vehicles" }).addTo(this.map)
    this.vehicleMarkersById = {}
    this.vehicleCanvas = new VehicleCanvasLayer()
    this.vehicleCanvas.addTo(this.map)
    this.vehicleCanvas.onSelect = (entry) => this.handleCanvasVehicleSelect(entry)
    this.pendingShare = this.readShareParams()
    this.mergeStoredCameraIntoShare()
    this.mergeStoredLayerStateIntoShare()
    this.transportMode = this.initialTransportMode()
    this.ensureExploreUi()
    this.youbike = new YoubikeLayer(this.map, { url: this.youbikeUrlValue, labels: this.youbikeLabelsValue })
    this.youbike.attach()
    this.bindYoubikeSidebar()
    this.initTrafficLayer()
    this.loadAlerts()
    this.alertRefreshTimer = setInterval(() => {
      if (!document.hidden) this.loadAlerts()
    }, ALERT_REFRESH_MS)
    this.onVisibilityChange = () => this.handleVisibilityChange()
    document.addEventListener("visibilitychange", this.onVisibilityChange)
    this.onPersistBeforeReload = () => {
      this.persistMapCamera()
      this.persistLayerState()
    }
    window.addEventListener("map:persist-before-reload", this.onPersistBeforeReload)

    this.ensureAllLayerGroups()

    if (this.shareHasCamera()) {
      this.map.setView(
        [ this.pendingShare.lat, this.pendingShare.lng ],
        this.pendingShare.z || this.map.getZoom() || 12,
        { animate: false }
      )
    } else {
      this.fitRegionBounds({ animate: false })
    }
    // Switching pages (規劃 / 查詢 / 各交通分頁) must not move the map: remember
    // the camera as it changes and again right before Turbo leaves the page.
    this.onCameraMoveEnd = () => {
      clearTimeout(this.cameraPersistTimer)
      this.cameraPersistTimer = setTimeout(() => this.persistMapCamera(), 250)
    }
    this.map.on("moveend", this.onCameraMoveEnd)
    this.onTurboBeforeVisit = () => this.persistMapCamera()
    document.addEventListener("turbo:before-visit", this.onTurboBeforeVisit)
    this.map.zoomControl.setPosition("topright")
    this.parallelTracksActive = (this.map.getZoom() ?? 12) >= PARALLEL_TRACK_MIN_ZOOM
    this.busBandsActive = (this.map.getZoom() ?? 12) >= BUS_BAND_MIN_ZOOM
    this.parallelOffsetZoomKey = this.parallelOffsetZoomKeyFor(this.map.getZoom() ?? 12)
    this.syncTransportModeChrome()

    this.refreshParallelTracksOnZoom = () => this.scheduleParallelTracksRefresh()
    this.refreshBusArrowsOnZoom = () => this.scheduleBusArrowRefresh()
    this.refreshStationLabelsOnView = () => {
      if (this.ignoreMapViewEvents) return
      this.scheduleStationLabelRefresh()
    }
    this.refreshVehiclesOnView = () => {
      if (this.ignoreMapViewEvents) return
      this.redrawVehicleCanvas()
      this.scheduleShareUrlUpdate()
    }
    this.syncStationMarkerZoom = () => this.syncStationMarkerVisibility()
    this.map.on("zoomend", this.syncStationMarkerZoom)
    this.syncStationMarkerVisibility()
    this.map.on("zoomend", this.refreshParallelTracksOnZoom)
    this.map.on("zoomend", this.refreshBusArrowsOnZoom)
    this.map.on("zoomend", this.refreshStationLabelsOnView)
    this.map.on("moveend", this.refreshStationLabelsOnView)
    this.map.on("zoomend", this.refreshVehiclesOnView)
    this.map.on("moveend", this.refreshVehiclesOnView)

    this.onFollowMapDrag = () => {
      if (this._autoPan || this.ignoreMapViewEvents) return
      if (!this.followedVehicleKey || !this.followCameraLocked) return
      this.followCameraLocked = false
      this.syncFollowBar()
    }
    this.map.on("dragstart", this.onFollowMapDrag)

    // Free map space on phones: collapse the expanded time panel when panning.
    this.onMobileMapDrag = () => {
      if (!window.matchMedia("(max-width: 767px)").matches) return
      window.dispatchEvent(new CustomEvent("map:collapse-time-scrubber"))
    }
    this.map.on("dragstart", this.onMobileMapDrag)

    this.ensureFollowBar()

    this.resizeHandler = () => this.invalidateMapSize()
    requestAnimationFrame(this.resizeHandler)
    setTimeout(this.resizeHandler, 100)
    setTimeout(this.resizeHandler, 500)
    window.addEventListener("resize", this.resizeHandler)

    this.mapReady = true
    this.syncPanelToggleStates()
    if (this.pendingShare?.at) this.setScrubberAt(this.pendingShare.at)
    this.syncSimulationFromScrubber()

    // Keep the full-screen boot veil until deep-linked route / share layers are
    // actually on the map. Docking to the HUD early re-enables clicks and shows
    // empty stops / geometry underneath — users think nothing loaded.
    if (!this.bootBlocksForPendingContent()) {
      this.dockBootHud()
    }

    // Never leave the UI locked under is-booting if something hangs (slow
    // /api/schedules densification has blocked checkboxes for 20s+).
    this.armBootWatchdog()

    try {
      await this.loadInitialRouteFromPage()
      const systemsBooted = await this.ensureInitialRouteLayers()
      this.syncSimulationFromScrubber()
      await this.applyShareParams()
      // Unlock UI before vehicle/schedule fetches. Waiting on /api/schedules
      // kept every checkbox and route control dead for tens of seconds.
      this.completeBoot()
      await this.restoreSelectedRouteAfterBoot()
      this.openPlanSidebarIfNeeded()
      this.schedulePrefetchNeighborRegions()
      this.scheduleShareUrlUpdate()
      if (!systemsBooted) {
        void this.bootVehicles().catch((error) => console.warn("bootVehicles failed", error))
      }
    } catch (error) {
      console.error("Map boot failed", error)
      this.completeBoot({ failed: true })
    }
  }

  armBootWatchdog(ms = 12000) {
    if (this.bootWatchdog) clearTimeout(this.bootWatchdog)
    this.bootWatchdog = setTimeout(() => {
      this.bootWatchdog = null
      if (!this.booting) return
      console.warn("Map boot watchdog fired — forcing UI unlock")
      this.completeBoot({ failed: true })
    }, ms)
  }

  bootBlocksForPendingContent() {
    if (this.initialRouteIdValue) return true
    if (new URLSearchParams(window.location.search).get("route")) return true
    if (this.pendingShare?.routes?.length) return true
    if (this.pendingShare?.busGroups?.length) return true
    // Ferry / flight auto-draw every line; keep the veil up until they land.
    if (this.transportMode === "ferry" || this.transportMode === "flight") return true
    return false
  }

  async loadInitialRouteFromPage() {
    const routeId = this.initialRouteIdValue || new URLSearchParams(window.location.search).get("route")
    if (!routeId) return

    const route = this.findRoute(routeId)
    const label = this.routeDisplayName(route) || routeId
    this.startBootTask(`route:${routeId}`, label)
    this.startBootTask("stops", this.t("boot.stops"))
    try {
      await this.openRouteDetail(routeId)
      this.finishBootTask(`route:${routeId}`)
      this.finishBootTask("stops")
    } catch (error) {
      this.finishBootTask(`route:${routeId}`, "error")
      this.finishBootTask("stops", "error")
      throw error
    }
  }

  // First dashboard visit: keep the map empty. Rail and bus layers stay cold
  // until the user toggles them (or a share / ?route= deep link asks for some).
  // Ferry / flight always open their full catalog — one chip click is enough.
  async ensureInitialRouteLayers() {
    if (this.initialRouteIdValue) return false

    if (this.visibleRouteLayerIds().length > 0) return false

    if (this.transportMode === "ferry" || this.transportMode === "flight") {
      this.syncTransportModeChrome()
      this.filterLayers()
      const routeIds = this.routeIdsForSystem(this.transportMode)
      if (routeIds.length && this.mapReady) {
        await this.setRouteLayersVisible(routeIds, true, {
          fitBounds: !this.cameraFromSession,
          quietBoot: true,
          afterSync: () => this.syncAllTransitCheckboxes()
        })
      }
      return false
    }

    if (this.pendingShare?.routes?.length || this.pendingShare?.busGroups?.length) {
      await this.ensureBusManifest()
      const groupRoutes = (this.pendingShare.busGroups || []).flatMap((group) => this.routeIdsForBusGroup(group))
      const shareRoutes = [ ...(this.pendingShare.routes || []), ...groupRoutes ]
        .filter((routeId, index, list) => routeId && list.indexOf(routeId) === index)
        .filter((routeId) => Boolean(this.findRoute(routeId)))
      if (shareRoutes.length > 0) {
        const busShare = shareRoutes.every((routeId) => Boolean(this.findRoute(routeId)?.city_id))
        if (busShare) await this.applyTransportMode("bus", { persist: false, loadRail: false })
        await this.setRouteLayersVisible(shareRoutes, true, {
          fitBounds: false,
          quietBoot: true,
          afterSync: () => {
            this.syncAllMetroCheckbox()
            this.syncAllTraCheckbox()
            this.syncAllTransitCheckbox()
          }
        })
        return false
      }
    }

    if (this.transportMode === "bus") {
      this.syncTransportModeChrome()
      this.filterLayers()
    }

    if (this.transportMode === "bike") {
      this.syncTransportModeChrome()
      this.filterLayers()
      this.activateBikeMode()
    }

    return false
  }

  routeIsBus(routeId) {
    return Boolean(this.findRoute(routeId)?.city_id)
  }

  routeIsFlight(routeId) {
    return this.routeTransportMode(routeId) === "flight"
  }

  routeIsFerry(routeId) {
    return this.routeTransportMode(routeId) === "ferry"
  }

  isAirportFeature(feature) {
    return feature?.properties?.feature_type === "airport"
  }

  routeTransportMode(routeId) {
    const route = this.findRoute(routeId)
    if (!route) return "rail"
    if (route.city_id) return "bus"
    const systemId = route.system_id || this.systemIdForRoute(routeId)
    if (systemId === "ferry") return "ferry"
    if (systemId === "flight") return "flight"
    return "rail"
  }

  transportModeForCategory(category) {
    if (category === "bus") return "bus"
    if (category === "ferry") return "ferry"
    if (category === "flight") return "flight"
    if (category === "bike") return "bike"
    return "rail"
  }

  systemIdForRoute(routeId) {
    const manifest = this.routesManifest || {}
    for (const [ systemId, routes ] of Object.entries(manifest)) {
      if (systemId === "bus") continue
      if (Array.isArray(routes) && routes.some((route) => route?.id === routeId)) return systemId
    }
    return null
  }

  initialTransportMode() {
    const fromPath = this.transportModeFromPath()
    if (fromPath) return fromPath

    if (this.hasTransportModeValue && TRANSPORT_MODES.includes(this.transportModeValue)) {
      return this.transportModeValue
    }

    const routeId = this.initialRouteIdValue || new URLSearchParams(window.location.search).get("route")
    if (routeId) return this.routeTransportMode(routeId)

    const shareRoutes = this.pendingShare?.routes || []
    if (shareRoutes.length > 0) {
      const modes = new Set(shareRoutes.map((id) => this.routeTransportMode(id)))
      if (modes.size === 1) return [ ...modes ][0]
    }
    if (this.pendingShare?.busGroups?.length) return "bus"

    return "rail"
  }

  pageModeFromPath() {
    const path = window.location.pathname.replace(/\/+$/, "") || "/"
    if (path === "/plan") return "plan"
    return "lookup"
  }

  transportModeFromPath() {
    const path = window.location.pathname.replace(/\/+$/, "") || "/"
    if (path === "/bus") return "bus"
    if (path === "/ferry") return "ferry"
    if (path === "/flight") return "flight"
    if (path === "/bike") return "bike"
    if (path === "/" || path === "/rail") return "rail"
    return null
  }

  transportModePath(mode = this.transportMode) {
    if (mode === "bus") return "/bus"
    if (mode === "ferry") return "/ferry"
    if (mode === "flight") return "/flight"
    if (mode === "bike") return "/bike"
    return "/"
  }

  syncTransportModePath(mode = this.transportMode) {
    if (this.pageModeFromPath() === "plan") return
    const path = this.transportModePath(mode)
    if (window.location.pathname === path) return
    const next = `${path}${window.location.search}`
    window.history.replaceState({}, "", next)
  }

  async selectTransportMode(event) {
    const mode = event.currentTarget?.dataset?.transportMode
    if (!TRANSPORT_MODES.includes(mode)) return
    event.preventDefault?.()
    // Prefer real page navigation between / and /bus.
    const path = this.transportModePath(mode)
    if (window.location.pathname !== path) {
      const url = `${path}${window.location.search}`
      if (window.Turbo?.visit) window.Turbo.visit(url)
      else window.location.assign(url)
      return
    }
    await this.applyTransportMode(mode)
  }

  async applyTransportMode(mode, { persist = false, loadRail = true } = {}) {
    if (!TRANSPORT_MODES.includes(mode)) return
    if (mode === this.transportMode && !this.transportModeSwitching) {
      this.syncTransportModeChrome()
      this.filterLayers()
      this.syncTransportModePath(mode)
      return
    }

    this.transportModeSwitching = true
    this.transportMode = mode
    this.syncTransportModePath(mode)
    this.syncTransportModeChrome()

    try {
      if (mode !== "bike" && this.youbike) {
        this.youbike.setRegionFilter(null)
        this.youbike.setEnabled(false)
      }

      if (mode === "bus") {
        await this.ensureBusManifest()
        this.visibleRouteLayerIds()
          .filter((routeId) => this.routeTransportMode(routeId) !== "bus")
          .forEach((routeId) => this.hideLayerWithCheckbox(routeId))
        this.activeCategory = "bus"
        this.filterLayers()
      } else if (mode === "ferry" || mode === "flight") {
        this.visibleRouteLayerIds()
          .filter((routeId) => this.routeTransportMode(routeId) !== mode)
          .forEach((routeId) => this.hideLayerWithCheckbox(routeId))
        this.activeCategory = mode
        this.filterLayers()
        const routeIds = this.routeIdsForSystem(mode)
        if (routeIds.length && this.mapReady) {
          await this.setRouteLayersVisible(routeIds, true, {
            fitBounds: !this.cameraFromSession,
            quietBoot: true,
            afterSync: () => this.syncAllTransitCheckboxes()
          })
        }
      } else if (mode === "bike") {
        this.visibleRouteLayerIds().forEach((routeId) => this.hideLayerWithCheckbox(routeId))
        this.activeCategory = "bike"
        this.filterLayers()
        this.activateBikeMode()
      } else {
        this.visibleRouteLayerIds()
          .filter((routeId) => this.routeTransportMode(routeId) !== "rail")
          .forEach((routeId) => this.hideLayerWithCheckbox(routeId))
        this.initializeCategoryFilter()
        this.filterLayers()
        if (loadRail && this.mapReady && this.autoDefaultLayersValue && !this.initialRouteIdValue) {
          await this.bootSystemsSequentially()
        }
      }
      this.syncAllTransitCheckboxes()
      this.updateOutOfStationTransfers()
      this.updateMetroDepots()
      this.updateBusDepots()
      this.scheduleVehicleRefresh()
    } finally {
      this.transportModeSwitching = false
      this.syncTransportModeChrome()
    }
  }

  syncTransportModeChrome() {
    if (this.hasTransportModeChipTarget) {
      this.transportModeChipTargets.forEach((chip) => {
        const active = chip.dataset.transportMode === this.transportMode
        chip.classList.toggle("map-transport-mode__chip--active", active)
        chip.setAttribute("aria-selected", active ? "true" : "false")
        chip.setAttribute("aria-pressed", active ? "true" : "false")
        if (active) chip.setAttribute("aria-current", "page")
        else chip.removeAttribute("aria-current")
        // Mode chips are links; avoid the invalid `disabled` property on anchors.
        chip.setAttribute("aria-disabled", this.transportModeSwitching ? "true" : "false")
        chip.classList.toggle("is-switching", this.transportModeSwitching)
      })
    }

    if (this.hasRailCategoryChipsTarget) {
      this.railCategoryChipsTarget.classList.toggle("hidden", this.transportMode !== "rail")
    }

    if (this.hasBusFiltersTarget) {
      this.busFiltersTarget.classList.toggle("hidden", this.transportMode !== "bus")
    }

    if (this.hasLayerSearchInputTarget) {
      const placeholder = this.layerSearchInputTarget.dataset[`${this.transportMode}Placeholder`] ||
        this.layerSearchInputTarget.dataset.railPlaceholder
      if (placeholder) this.layerSearchInputTarget.placeholder = placeholder
    }

  }

  bindYoubikeSidebar() {
    if (!this.youbike) return
    this.youbike.bindSidebar({
      statusEl: this.hasYoubikeStatusTarget ? this.youbikeStatusTarget : null,
      displayChips: this.hasYoubikeDisplayChipTarget ? this.youbikeDisplayChipTargets : []
    })
  }

  changeYoubikeDisplay(event) {
    const mode = event.currentTarget?.dataset?.youbikeDisplay
    this.youbike?.setDisplayMode(mode)
  }

  // Bike station name search: the API looks across all feeds, then flies there.
  searchYoubikeStations(event) {
    if (this.youbikeSearchTimer) clearTimeout(this.youbikeSearchTimer)
    const query = String(event?.currentTarget?.value || "").trim()
    if (!query) {
      this.youbikeSearchAbort?.abort()
      this.renderYoubikeSearchResults([])
      return
    }
    this.youbikeSearchTimer = setTimeout(() => this.runYoubikeSearch(query), 250)
  }

  async runYoubikeSearch(query) {
    if (!this.youbike) return
    this.youbikeSearchAbort?.abort()
    const abort = new AbortController()
    this.youbikeSearchAbort = abort
    this.renderYoubikeSearchStatus(this.youbikeLabelsValue?.search_loading || "…")
    try {
      const stations = await this.youbike.searchStations(query, { signal: abort.signal })
      if (abort.signal.aborted) return
      this.renderYoubikeSearchResults(stations)
    } catch (error) {
      if (error?.name === "AbortError") return
      this.renderYoubikeSearchStatus(this.youbikeLabelsValue?.search_error || "")
    }
  }

  renderYoubikeSearchStatus(text) {
    if (!this.hasYoubikeSearchResultsTarget) return
    const list = this.youbikeSearchResultsTarget
    list.replaceChildren()
    if (!text) return
    const item = document.createElement("li")
    item.className = "youbike-search-results__status"
    item.textContent = text
    list.append(item)
  }

  renderYoubikeSearchResults(stations) {
    if (!this.hasYoubikeSearchResultsTarget) return
    const list = this.youbikeSearchResultsTarget
    list.replaceChildren()
    if (!stations?.length) {
      const query = this.hasYoubikeSearchInputTarget ? String(this.youbikeSearchInputTarget.value || "").trim() : ""
      if (!query) return
      const item = document.createElement("li")
      item.className = "youbike-search-results__status"
      item.textContent = this.youbikeLabelsValue?.search_no_results || ""
      list.append(item)
      return
    }
    stations.forEach((station) => {
      const item = document.createElement("li")
      const button = document.createElement("button")
      button.type = "button"
      button.className = "youbike-search-results__item"
      const name = document.createElement("span")
      name.className = "youbike-search-results__name"
      name.textContent = station.name || ""
      const meta = document.createElement("span")
      meta.className = "youbike-search-results__meta"
      const bikes = Number.isFinite(Number(station.bikes)) ? Number(station.bikes) : ""
      const docks = Number.isFinite(Number(station.docks)) ? Number(station.docks) : ""
      const labels = this.youbikeLabelsValue || {}
      meta.textContent = [
        labels.rent && bikes !== "" ? `${labels.rent} ${bikes}` : "",
        labels.return && docks !== "" ? `${labels.return} ${docks}` : "",
        station.district || ""
      ].filter(Boolean).join(" · ")
      button.append(name, meta)
      button.addEventListener("click", () => {
        if (this.element.classList.contains("map-split-layout--layers-open")) this.closeMobileLayers()
        this.youbike?.focusStation(station)
      })
      item.append(button)
      list.append(item)
    })
  }

  activateBikeMode() {
    if (!this.youbike) return
    this.bindYoubikeSidebar()
    this.youbike.setRegionFilter(null)
    this.invalidateMapSize()
    this.youbike.setEnabled(true)
  }

  async bootSystemsSequentially() {
    const specs = this.bootSystemSpecs()
    if (specs.length === 0) return

    if (this.booting) specs.forEach((spec) => this.queueBootTask(`system:${spec.id}`, spec.label))
    await this.yieldToPaint()

    for (const spec of specs) {
      if (this.booting) this.startBootTask(`system:${spec.id}`, spec.label)
      try {
        await this.setRouteLayersVisible(spec.routeIds, true, {
          fitBounds: false,
          quietBoot: true,
          afterSync: () => this.syncAllTransitCheckboxes()
        })
        await this.bootVehiclesForRoutes(spec.routeIds)
        this.finishBootTask(`system:${spec.id}`)
      } catch (error) {
        console.warn("system boot failed", spec.id, error)
        this.finishBootTask(`system:${spec.id}`, "error")
      }
      await this.yieldToPaint()
    }

    if (!this.shareHasCamera()) this.fitRegionBounds()
    this.syncAllTransitCheckboxes()
  }

  bootSystemSpecs() {
    const preferred = [
      "tra",
      "hsr",
      "other",
      "taipei_metro",
      "taoyuan_metro",
      "new_taipei_metro",
      "taichung_metro",
      "kaohsiung_metro",
      "sugar_railway"
    ]
    const allowed = new Set(this.routeIdsForViewRegion(this.viewRegion))
    const specs = []
    const used = new Set()
    const push = (systemId) => {
      if (systemId === "bus" || systemId === "ferry" || systemId === "flight") return
      const routeIds = this.routeIdsForSystem(systemId).filter((routeId) => allowed.has(routeId))
      if (!routeIds.length || used.has(systemId)) return
      used.add(systemId)
      specs.push({ id: systemId, label: this.systemBootName(systemId), routeIds })
    }

    preferred.forEach(push)
    Object.keys(this.routesManifest || {}).forEach((systemId) => push(systemId))
    return specs
  }

  readViewRegion() {
    try {
      const stored = window.localStorage?.getItem(VIEW_REGION_STORAGE_KEY)
      if (VIEW_REGION_IDS.includes(stored)) return stored
    } catch (_error) {
      // ignore storage
    }
    return "north"
  }

  persistViewRegion(regionId) {
    try {
      window.localStorage?.setItem(VIEW_REGION_STORAGE_KEY, regionId)
    } catch (_error) {
      // ignore storage
    }
  }

  shareHasCamera() {
    return Number.isFinite(this.pendingShare?.lat) && Number.isFinite(this.pendingShare?.lng)
  }

  mergeStoredCameraIntoShare() {
    if (this.shareHasCamera()) return
    try {
      const raw = window.sessionStorage?.getItem(MAP_CAMERA_STORAGE_KEY)
      if (!raw) return
      const stored = JSON.parse(raw)
      const lat = Number(stored?.lat)
      const lng = Number(stored?.lng)
      const z = Number(stored?.z)
      if (!Number.isFinite(lat) || !Number.isFinite(lng)) return
      this.pendingShare = {
        ...(this.pendingShare || {}),
        lat,
        lng,
        z: Number.isFinite(z) ? z : null
      }
      // Coming from another page of the app: keep the view, don't re-fit it.
      this.cameraFromSession = true
    } catch (_error) {
      // ignore storage
    }
  }

  persistMapCamera() {
    if (!this.map) return
    try {
      const center = this.map.getCenter()
      if (!center) return
      window.sessionStorage?.setItem(MAP_CAMERA_STORAGE_KEY, JSON.stringify({
        lat: center.lat,
        lng: center.lng,
        z: this.map.getZoom()
      }))
    } catch (_error) {
      // ignore storage
    }
  }

  fitRegionBounds({ animate = true } = {}) {
    if (!this.map) return

    const spec = VIEW_REGIONS[this.viewRegion]
    const bounds = spec?.bounds || LEAFLET_BOUNDS
    this.map.fitBounds(bounds, { animate, maxZoom: 12, padding: [ 24, 24 ] })
  }

  routeIdsForViewRegion(regionId) {
    const spec = VIEW_REGIONS[regionId]
    if (!spec) return []

    const ids = []
    ;(spec.systems || []).forEach((systemId) => {
      ids.push(...this.routeIdsForSystem(systemId))
    })
    ;(spec.extraRouteIds || []).forEach((routeId) => {
      if (this.findRoute(routeId)) ids.push(routeId)
    })
    return Array.from(new Set(ids))
  }

  syncRegionChips() {
    if (!this.hasRegionChipTarget) return

    this.regionChipTargets.forEach((chip) => {
      const active = chip.dataset.regionId === this.viewRegion
      chip.setAttribute("aria-pressed", active ? "true" : "false")
      chip.classList.toggle("time-scrubber__btn--active", active)
      chip.disabled = this.regionSwitching
    })
  }

  async selectViewRegion(event) {
    const regionId = event.currentTarget?.dataset?.regionId
    if (!VIEW_REGION_IDS.includes(regionId)) return
    if (regionId === this.viewRegion) {
      this.fitRegionBounds()
      return
    }

    await this.applyViewRegion(regionId, { persist: true })
  }

  async applyViewRegion(regionId, { persist = false } = {}) {
    if (!VIEW_REGION_IDS.includes(regionId) || this.regionSwitching) return

    this.viewRegion = regionId
    if (persist) this.persistViewRegion(regionId)
    this.syncRegionChips()
    this.fitRegionBounds()

    if (!this.mapReady || !this.autoDefaultLayersValue) return
    if (this.initialRouteIdValue) return
    if (this.transportMode !== "rail") return

    this.regionSwitching = true
    this.syncRegionChips()
    const keep = new Set(this.routeIdsForViewRegion(regionId))
    this.visibleRouteLayerIds().forEach((routeId) => {
      if (!keep.has(routeId)) this.hideLayerWithCheckbox(routeId)
    })

    try {
      await this.bootSystemsSequentially()
      this.syncAllTransitCheckboxes()
      this.schedulePrefetchNeighborRegions()
    } finally {
      this.regionSwitching = false
      this.syncRegionChips()
    }
  }

  schedulePrefetchNeighborRegions() {
    const neighbors = VIEW_REGION_NEIGHBORS[this.viewRegion] || []
    if (neighbors.length === 0) return

    const run = () => {
      this.prefetchRegionGeoJSON(neighbors)
    }
    if (typeof window.requestIdleCallback === "function") {
      window.requestIdleCallback(run, { timeout: 4500 })
    } else {
      setTimeout(run, 1200)
    }
  }

  async prefetchRegionGeoJSON(regionIds) {
    const candidates = []
    for (const regionId of regionIds) {
      for (const routeId of this.routeIdsForViewRegion(regionId)) {
        const route = this.findRoute(routeId)
        if (!route || route.city_id) continue // never prefetch bus
        const url = route.file || route.url
        if (!url || this.geoJSONCache[url]) continue
        candidates.push({ routeId, url, priority: this.prefetchRoutePriority(route) })
      }
    }

    const limited = candidates
      .sort((a, b) => a.priority - b.priority || a.routeId.localeCompare(b.routeId))
      .slice(0, PREFETCH_NEIGHBOR_ROUTE_LIMIT)

    for (const { url } of limited) {
      try {
        await this.fetchGeoJSON(url)
      } catch (_error) {
        // prefetch is best-effort
      }
    }
  }

  prefetchRoutePriority(route) {
    const id = String(route?.id || "")
    if (id === "taiwan_hsr") return 0
    if (id.includes("metro") || [ "circular", "airport_mrt", "airport_mrt_express" ].includes(id)) return 1
    if (id.includes("western_trunk") || id.includes("mountain_line") || id.includes("sea_line")) return 2
    return 3
  }

  async bootVehicles() {
    await this.bootVehiclesForRoutes(this.visibleRouteLayerIds())
  }

  async bootVehiclesForRoutes(routeIds) {
    const ids = Array.from(new Set(routeIds || [])).filter(Boolean)
    if (ids.length === 0) return

    const scheduleIds = this.vehicleApiRouteIds(ids)
    await this.ensureScheduleSnapshots(scheduleIds)
    this.refreshLocalFleet({ resync: true })

    const nearLive = this.isNearLiveClock()
    const serverRouteIds = nearLive
      ? scheduleIds
      : scheduleIds.filter((id) => !this.snapshotHasTrips(id))
    if (serverRouteIds.length === 0) return

    await this.fetchServerVehiclesInChunks(serverRouteIds, { nearLive, incremental: true })
  }

  dockBootHud() {
    this.element.classList.add("is-booting-map")
  }

  queueBootTask(id, label) {
    if (!this.bootTasks) this.bootTasks = []
    const existing = this.bootTasks.find((task) => task.id === id)
    if (existing) {
      existing.label = label
      if (existing.status !== "done" && existing.status !== "error") existing.status = "pending"
    } else {
      this.bootTasks.push({ id, label, status: "pending" })
    }
  }

  startBootTask(id, label) {
    if (!this.bootTasks) this.bootTasks = []
    const existing = this.bootTasks.find((task) => task.id === id)
    if (existing) {
      existing.label = label
      existing.status = "loading"
    } else {
      this.bootTasks.push({ id, label, status: "loading" })
    }
  }

  finishBootTask(id, status = "done") {
    const task = this.bootTasks?.find((entry) => entry.id === id)
    if (task) task.status = status === "error" ? "error" : "done"
  }

  completeBoot() {
    if (this.bootWatchdog) {
      clearTimeout(this.bootWatchdog)
      this.bootWatchdog = null
    }
    this.booting = false
    this.element.classList.remove("is-booting")
    this.element.classList.remove("is-booting-map")
    this.element.setAttribute("aria-busy", "false")
    if (this.mapReady) this.setLayerControlsDisabled(false)
    if (this.mapReady && this.simulationAt) this.scheduleVehicleRefresh()
  }

  async openRouteDetail(routeId) {
    if (!routeId) return

    if (!this.findRoute(routeId)) await this.ensureBusManifest()

    const routeMode = this.routeTransportMode(routeId)
    if (routeMode !== this.transportMode) {
      await this.applyTransportMode(routeMode, { persist: true, loadRail: false })
    }

    this.selectedRouteId = routeId
    this.syncRouteSelectionUI()
    this.applyRouteEmphasis()

    const checkbox = this.checkboxForLayer(routeId)
    if (!this.layerVisible[routeId]) {
      await this.showLayer(routeId, { checkbox, fitBounds: true })
    } else if (this.map) {
      this.fitLayerBounds(routeId)
    }

    await this.displayRouteStops(routeId)
    this.refreshStationLabels()
    this.syncRouteDisplayButton()
  }

  allLayerIds() {
    return [ ...BASE_LAYERS, ...this.routeLayerIds() ]
  }

  // Warm only base + rail groups at boot. Bus catalogs have thousands of routes;
  // pre-creating a FeatureGroup for each freezes the main thread and leaves
  // checkboxes stuck disabled under is-booting.
  ensureAllLayerGroups() {
    BASE_LAYERS.forEach((layerId) => this.ensureLayerGroup(layerId))

    Object.entries(this.routesManifest || {}).forEach(([ systemId, routes ]) => {
      if (systemId === "bus" || !Array.isArray(routes)) return

      routes.forEach((route) => {
        if (route.id) this.ensureLayerGroup(route.id)
      })
    })
  }

  ensureLayerGroup(layerId) {
    if (!layerId) return null
    if (this.layerGroups[layerId]) return this.layerGroups[layerId]

    const L = window.L
    if (!L) return null

    this.layerGroups[layerId] = L.featureGroup()
    this.layerVisible[layerId] = false
    this.layerLoadGeneration[layerId] = 0
    return this.layerGroups[layerId]
  }

  routeLayerIds() {
    return [ ...this.routeIndex().byId.keys() ]
  }

  // visibleRouteLayerIds() is hot (called per route while rendering), so its
  // result is cached until any layerVisible entry changes.
  trackedLayerVisibility() {
    const invalidate = () => { this.visibleRouteCache = null }
    invalidate()
    return new Proxy({}, {
      set(target, key, value) {
        if (target[key] !== value) invalidate()
        target[key] = value
        return true
      },
      deleteProperty(target, key) {
        if (key in target) invalidate()
        delete target[key]
        return true
      }
    })
  }

  visibleRouteState() {
    const index = this.routeIndex()
    const cached = this.visibleRouteCache
    if (cached && cached.index === index) return cached

    const layerIds = []
    const busBandRoutes = []
    index.byId.forEach((route, layerId) => {
      if (!this.layerVisible[layerId]) return
      layerIds.push(layerId)
      if (this.routeUsesBusBands(route)) busBandRoutes.push(route)
    })
    busBandRoutes.sort((left, right) => String(left.id).localeCompare(String(right.id)))

    this.visibleRouteCache = { index, layerIds, busBandRoutes }
    return this.visibleRouteCache
  }

  findRoute(layerId) {
    return this.routeIndex().byId.get(layerId) || null
  }

  routesWithRef(ref) {
    return this.routeIndex().byRef.get(ref) || []
  }

  routeIndex() {
    const manifest = this.routesManifest || {}
    const cached = this.routeIndexCache
    if (cached && cached.manifest === manifest && cached.bus === manifest.bus) return cached

    const byId = new Map()
    const byRef = new Map()
    for (const [ systemId, routes ] of Object.entries(manifest)) {
      if (!Array.isArray(routes)) continue

      routes.forEach((route) => {
        if (!route?.id) return

        const existing = byId.get(route.id)
        // Prefer the bus-catalog row when the same id appears twice.
        if (existing) {
          if (existing.city_id || !route.city_id) return
          const priorRef = existing.ref
          if (priorRef != null && byRef.has(priorRef)) {
            byRef.set(priorRef, byRef.get(priorRef).filter((row) => row.id !== route.id))
          }
        }

        if (!route.system_id) route.system_id = systemId
        byId.set(route.id, route)
        if (route.ref == null) return
        if (!byRef.has(route.ref)) byRef.set(route.ref, [])
        byRef.get(route.ref).push(route)
      })
    }

    this.routeIndexCache = { manifest, bus: manifest.bus, byId, byRef }
    return this.routeIndexCache
  }

  async loadOutOfStationTransfers() {
    try {
      const response = await fetch(this.outOfStationTransfersUrlValue, { cache: "force-cache" })
      if (!response.ok) throw new Error("out-of-station transfers missing")

      this.outOfStationTransfers = await response.json()
      this.outOfStationEndpointKeys = this.buildOutOfStationEndpointKeys(this.outOfStationTransfers)
      this.transferKindByEndpointKey = this.buildTransferKindByEndpointKey(this.outOfStationTransfers)
    } catch (error) {
      console.error("Failed to load out-of-station transfers", error)
      this.outOfStationTransfers = []
      this.outOfStationEndpointKeys = new Set()
      this.transferKindByEndpointKey = new Map()
    }
  }

  expandTransferEndpointRouteIds(routeId) {
    if (DANHAI_LAYER_IDS.has(routeId) || routeId === DANHAI_SCHEDULE_ROUTE_ID) {
      return [ ...DANHAI_LAYER_IDS ]
    }

    return routeId ? [ routeId ] : []
  }

  buildOutOfStationEndpointKeys(transfers) {
    const keys = new Set()

    transfers.forEach((transfer) => {
      transfer.endpoints?.forEach((endpoint) => {
        if (!endpoint.route_id || !endpoint.ref) return

        this.expandTransferEndpointRouteIds(endpoint.route_id).forEach((routeId) => {
          this.transferStationRefs(endpoint.ref).forEach((stationRef) => {
            keys.add(this.stationKey(routeId, stationRef))
          })
        })
      })
    })

    return keys
  }

  buildTransferKindByEndpointKey(transfers) {
    const kindByKey = new Map()

    transfers.forEach((transfer) => {
      const kind = this.transferKind(transfer)
      transfer.endpoints?.forEach((endpoint) => {
        if (!endpoint.route_id || !endpoint.ref) return

        this.expandTransferEndpointRouteIds(endpoint.route_id).forEach((routeId) => {
          this.transferStationRefs(endpoint.ref).forEach((stationRef) => {
            kindByKey.set(this.stationKey(routeId, stationRef), kind)
          })
        })
      })
    })

    return kindByKey
  }

  transferKind(transfer) {
    const kind = transfer?.kind
    if (kind === "passage") return "passage"
    if (kind === "walk_transfer") return "walk_transfer"
    if (kind === "fare_discount") return "fare_discount"
    return "fare_discount"
  }

  transferNoteForKind(kind) {
    if (kind === "passage") return this.t("transfer.passage")
    if (kind === "walk_transfer") return this.t("transfer.walk_transfer")
    if (kind === "fare_discount") return this.t("transfer.fare_discount")
    return this.t("transfer.generic")
  }

  async loadMetroDepots() {
    try {
      const response = await fetch(this.metroDepotsUrlValue, { cache: "force-cache" })
      if (!response.ok) throw new Error("metro depots missing")

      this.metroDepots = await response.json()
    } catch (error) {
      console.error("Failed to load metro depots", error)
      this.metroDepots = []
    }
  }

  async loadBusDepots() {
    try {
      const response = await fetch(this.busDepotsUrlValue, { cache: "no-cache" })
      if (!response.ok) throw new Error("bus depots missing")

      const data = await response.json()
      this.busDepots = Array.isArray(data) ? data : []
    } catch (error) {
      console.error("Failed to load bus depots", error)
      this.busDepots = []
    }
    this.updateBusDepots()
  }

  async loadRoutesManifest() {
    try {
      // no-cache: revalidate so reorganized file paths are not stuck behind force-cache
      const response = await fetch(this.routesManifestUrlValue, { cache: "no-cache" })
      if (!response.ok) throw new Error("routes manifest missing")
      this.routesManifest = await response.json()
      this.busManifestLoaded = Array.isArray(this.routesManifest?.bus)
      const { colorsByPrefix, routesByLineRef } = this.buildLineColorMap()
      this.lineColorsByPrefix = colorsByPrefix
      this.routesByLineRef = routesByLineRef

      // Bus catalog is split out of the rail manifest for first paint — load when needed.
      if (this.transportMode === "bus" || this.initialRouteNeedsBusManifest()) {
        await this.ensureBusManifest()
      }
    } catch (error) {
      console.error("Failed to load routes manifest", error)
      this.routesManifest = {}
      this.busManifestLoaded = false
      this.lineColorsByPrefix = {}
      this.routesByLineRef = {}
    }
  }

  initialRouteNeedsBusManifest() {
    const routeId = this.initialRouteIdValue
    if (!routeId) return false
    // Bus ids are not in the rail-only manifest yet; any share/deeplink may need bus.
    if (String(routeId).includes("_") && !this.findRoute(routeId)) return true
    const share = this.pendingShare?.routes || []
    return share.some((id) => !this.findRoute(id))
  }

  async ensureBusManifest() {
    if (this.busManifestLoaded) return this.routesManifest?.bus || []
    if (this.busManifestPromise) return this.busManifestPromise

    this.busManifestPromise = (async () => {
      try {
        const response = await fetch(this.busManifestUrlValue, { cache: "no-cache" })
        if (!response.ok) throw new Error("bus manifest missing")
        const payload = await response.json()
        const buses = Array.isArray(payload?.bus) ? payload.bus : (Array.isArray(payload) ? payload : [])
        this.routesManifest = this.routesManifest || {}
        this.routesManifest.bus = buses
        this.busManifestLoaded = true
        const { colorsByPrefix, routesByLineRef } = this.buildLineColorMap()
        this.lineColorsByPrefix = colorsByPrefix
        this.routesByLineRef = routesByLineRef
        return buses
      } catch (error) {
        console.error("Failed to load bus manifest", error)
        this.routesManifest = this.routesManifest || {}
        this.routesManifest.bus = this.routesManifest.bus || []
        this.busManifestLoaded = true
        return this.routesManifest.bus
      } finally {
        this.busManifestPromise = null
      }
    })()

    return this.busManifestPromise
  }

  routesToLoad(layerId) {
    return this.routesForLayer(layerId)
  }

  routesForLayer(layerId) {
    const route = this.findRoute(layerId)
    if (!route) return this.routesManifest[layerId] || []

    return [ route ]
  }

  routeSystemRefKey(systemId, ref) {
    return systemId && ref ? `${systemId}:${ref}` : null
  }

  buildLineColorMap() {
    const colorsByPrefix = {}
    const routesByLineRef = {}

    Object.entries(this.routesManifest).forEach(([ systemId, routes ]) => {
      if (!Array.isArray(routes)) return

      routes.forEach((route) => {
        if (!route.ref) return

        const key = this.routeSystemRefKey(systemId, route.ref)
        if (!routesByLineRef[key]) routesByLineRef[key] = []
        routesByLineRef[key].push(route)

        if (!route.branch_of) colorsByPrefix[key] = this.routeDisplayColor(route) || route.color
      })
    })

    return { colorsByPrefix, routesByLineRef }
  }

  routesForSystemRef(systemId, ref) {
    return this.routesByLineRef[this.routeSystemRefKey(systemId, ref)] || []
  }

  routesForLinePrefix(prefix) {
    const visibleIds = new Set(this.visibleRouteLayerIds())
    const visibleRoutes = []
    const allRoutes = []

    Object.entries(this.routesManifest).forEach(([ systemId, routeList ]) => {
      if (!Array.isArray(routeList)) return

      routeList.forEach((route) => {
        if (route.ref !== prefix) return

        allRoutes.push(route)
        if (visibleIds.has(route.id)) visibleRoutes.push(route)
      })
    })

    return visibleRoutes.length > 0 ? visibleRoutes : allRoutes
  }

  async resetView() {
    await this.showAllTransit()
  }

  async showAllMetro() {
    if (!this.mapReady || !this.map) return

    await this.setAllMetroLayersVisible(true, { fitBounds: true })
  }

  async showAllTra() {
    if (!this.mapReady || !this.map) return

    await this.setAllTraLayersVisible(true, { fitBounds: true })
  }

  async showAllTransit() {
    if (!this.mapReady || !this.map) return

    await this.setAllTransitLayersVisible(true, { fitBounds: true })
  }

  resetViewport() {
    if (!this.mapReady || !this.map) return

    this.fitRegionBounds()
  }

  toggleLayersPanel() {
    if (!this.hasLayersPanelTarget) return

    this.layersPanelTarget.classList.toggle("map-ui-panel--collapsed")
    const collapsed = this.layersPanelTarget.classList.contains("map-ui-panel--collapsed")
    this.element.classList.toggle("map-split-layout--sidebar-collapsed", collapsed)
    this.syncPanelToggleState(this.layersPanelTarget)
    window.dispatchEvent(new CustomEvent("map-split:resize"))
    this.invalidateMapSize()
  }

  openMobileLayers() {
    if (!this.hasLayersSidebarTarget) return
    // Clear any leftover drag offset first so the CSS slide-up can run from bottom.
    this.resetMobileSheetOffset()
    // Force a layout pass so the closed translateY baseline is applied before opening.
    void this.layersSidebarTarget.offsetHeight
    this.element.classList.add("map-split-layout--layers-open")
    document.body.classList.add("overflow-hidden")
    this.syncMobileSidebarAria(true)
    this.invalidateMapSize()
    if (this.hasLayerSearchInputTarget) this.layerSearchInputTarget.focus()
    else if (this.itineraryOriginInput()) this.itineraryOriginInput().focus()
  }

  closeMobileLayers() {
    if (!this.hasLayersSidebarTarget) return
    this.element.classList.remove("map-split-layout--layers-open")
    document.body.classList.remove("overflow-hidden")
    this.syncMobileSidebarAria(false)
    this.resetMobileSheetOffset()
    this.invalidateMapSize()
  }

  // Swipe the grabber down to dismiss the layers bottom sheet on phones.
  startMobileSheetDrag(event) {
    if (!window.matchMedia("(max-width: 767px)").matches) return
    if (!this.element.classList.contains("map-split-layout--layers-open")) return
    if (event.button !== undefined && event.button !== 0) return
    if (!this.hasLayersSidebarTarget) return

    const sidebar = this.layersSidebarTarget
    const startY = event.clientY
    let deltaY = 0
    sidebar.classList.add("map-sheet--dragging")
    event.currentTarget?.setPointerCapture?.(event.pointerId)

    const onMove = (moveEvent) => {
      deltaY = Math.max(0, moveEvent.clientY - startY)
      sidebar.style.transform = `translateY(${deltaY}px)`
    }
    const onUp = () => {
      sidebar.classList.remove("map-sheet--dragging")
      event.currentTarget?.removeEventListener?.("pointermove", onMove)
      event.currentTarget?.removeEventListener?.("pointerup", onUp)
      event.currentTarget?.removeEventListener?.("pointercancel", onUp)

      const dismiss = deltaY > Math.min(140, sidebar.clientHeight * 0.28)
      if (dismiss) {
        this.closeMobileLayers()
      } else {
        this.resetMobileSheetOffset()
      }
    }

    event.currentTarget?.addEventListener?.("pointermove", onMove)
    event.currentTarget?.addEventListener?.("pointerup", onUp)
    event.currentTarget?.addEventListener?.("pointercancel", onUp)
  }

  resetMobileSheetOffset() {
    if (!this.hasLayersSidebarTarget) return
    this.layersSidebarTarget.style.removeProperty("transform")
    this.layersSidebarTarget.classList.remove("map-sheet--dragging")
  }

  syncMobileSidebarAria(open) {
    if (!this.hasLayersSidebarTarget) return
    if (window.matchMedia("(max-width: 767px)").matches) {
      this.layersSidebarTarget.setAttribute("aria-hidden", (!open).toString())
    } else {
      this.layersSidebarTarget.removeAttribute("aria-hidden")
    }
  }

  openLegend(event) {
    event?.preventDefault()
    const trigger = this.element.querySelector("#map-legend-dialog-root")
    trigger?.click()
  }

  // Freehand "draw the correct route" mode used by the problem-report form.
  // strokes: array of [[lng, lat], ...]; onDone(strokes) / onCancel() callbacks.
  startRouteDrawing({ strokes = [], onDone, onCancel } = {}) {
    if (!this.map) return
    this.stopRouteDrawing({ cancel: true })

    const container = this.map.getContainer()
    const state = {
      container,
      onDone,
      onCancel,
      mode: "pen",
      strokes: strokes.map((stroke) => stroke.map((pt) => [pt[0], pt[1]])),
      active: null,
      pointerId: null,
      lastPoint: null,
      layer: L.layerGroup().addTo(this.map),
      saved: {
        touchAction: container.style.touchAction,
        dragging: this.map.dragging.enabled(),
        touchZoom: this.map.touchZoom.enabled(),
        doubleClickZoom: this.map.doubleClickZoom.enabled(),
        boxZoom: this.map.boxZoom.enabled()
      }
    }
    this.routeDraw = state

    const insideUi = (target) => !!target?.closest?.(".map-draw-bar, .leaflet-control")
    const insideMap = (target) => container.contains(target)

    state.onPointerDown = (event) => {
      if (state.mode !== "pen" || !insideMap(event.target) || insideUi(event.target)) return
      if (event.pointerType === "mouse" && event.button !== 0) return
      event.preventDefault()
      event.stopImmediatePropagation()
      state.pointerId = event.pointerId
      const latlng = this.map.mouseEventToLatLng(event)
      state.active = [[latlng.lng, latlng.lat]]
      state.lastPoint = this.map.mouseEventToContainerPoint(event)
      this.renderRouteDraw()
    }
    state.onPointerMove = (event) => {
      if (!state.active || event.pointerId !== state.pointerId) return
      event.preventDefault()
      const point = this.map.mouseEventToContainerPoint(event)
      if (state.lastPoint && point.distanceTo(state.lastPoint) < 3) return
      const latlng = this.map.mouseEventToLatLng(event)
      state.active.push([latlng.lng, latlng.lat])
      state.lastPoint = point
      this.renderRouteDraw()
    }
    state.onPointerUp = (event) => {
      if (!state.active || event.pointerId !== state.pointerId) return
      if (state.active.length >= 2) state.strokes.push(state.active)
      state.active = null
      state.pointerId = null
      state.lastPoint = null
      this.renderRouteDraw()
    }
    // Swallow the click that follows a stroke so map layers don't react to it.
    state.onClick = (event) => {
      if (!insideMap(event.target) || insideUi(event.target)) return
      event.preventDefault()
      event.stopImmediatePropagation()
    }

    document.addEventListener("pointerdown", state.onPointerDown, true)
    document.addEventListener("pointermove", state.onPointerMove, true)
    document.addEventListener("pointerup", state.onPointerUp, true)
    document.addEventListener("pointercancel", state.onPointerUp, true)
    document.addEventListener("click", state.onClick, true)
    document.addEventListener("dblclick", state.onClick, true)

    state.bar = this.buildRouteDrawBar()
    container.appendChild(state.bar)
    container.classList.add("map--route-draw")
    this.setRouteDrawMode("pen")
    this.renderRouteDraw()

    // Zoom to the existing drawing so the user lands where they left off.
    const existing = state.strokes.flat().map(([lng, lat]) => [lat, lng])
    if (existing.length >= 2) this.map.fitBounds(L.latLngBounds(existing), { padding: [60, 60], maxZoom: 18 })
  }

  buildRouteDrawBar() {
    const bar = document.createElement("div")
    bar.className = "map-draw-bar"
    const hint = document.createElement("p")
    hint.className = "map-draw-bar__hint"
    hint.textContent = this.t("route_draw.hint")
    const row = document.createElement("div")
    row.className = "map-draw-bar__row"

    const addButton = (key, className, handler) => {
      const button = document.createElement("button")
      button.type = "button"
      button.className = `map-draw-bar__btn ${className || ""}`.trim()
      button.dataset.drawAction = key
      button.textContent = this.t(`route_draw.${key}`)
      button.addEventListener("click", (event) => {
        event.preventDefault()
        event.stopPropagation()
        handler()
      })
      row.appendChild(button)
      return button
    }

    addButton("pen", "", () => this.setRouteDrawMode("pen"))
    addButton("pan", "", () => this.setRouteDrawMode("pan"))
    addButton("undo", "", () => {
      this.routeDraw?.strokes.pop()
      this.renderRouteDraw()
    })
    addButton("clear", "", () => {
      if (!this.routeDraw) return
      this.routeDraw.strokes = []
      this.renderRouteDraw()
    })
    addButton("cancel", "", () => this.stopRouteDrawing({ cancel: true }))
    addButton("done", "map-draw-bar__btn--primary", () => this.stopRouteDrawing({ cancel: false }))

    bar.append(hint, row)
    L.DomEvent.disableClickPropagation(bar)
    L.DomEvent.disableScrollPropagation(bar)
    return bar
  }

  setRouteDrawMode(mode) {
    const state = this.routeDraw
    if (!state) return
    state.mode = mode
    const pen = mode === "pen"
    state.container.style.touchAction = pen ? "none" : state.saved.touchAction
    state.container.classList.toggle("map--route-draw-pen", pen)
    const toggle = (handler, enabled) => (enabled ? handler.enable() : handler.disable())
    toggle(this.map.dragging, !pen && state.saved.dragging)
    toggle(this.map.touchZoom, !pen && state.saved.touchZoom)
    toggle(this.map.doubleClickZoom, !pen && state.saved.doubleClickZoom)
    toggle(this.map.boxZoom, !pen && state.saved.boxZoom)
    state.bar?.querySelectorAll("[data-draw-action='pen'], [data-draw-action='pan']").forEach((button) => {
      button.classList.toggle("is-active", button.dataset.drawAction === mode)
    })
  }

  renderRouteDraw() {
    const state = this.routeDraw
    if (!state) return
    state.layer.clearLayers()
    const style = { color: "#e11d48", weight: 5, opacity: 0.9, lineCap: "round", lineJoin: "round", interactive: false }
    const all = state.active ? [...state.strokes, state.active] : state.strokes
    all.forEach((stroke) => {
      L.polyline(stroke.map(([lng, lat]) => [lat, lng]), style).addTo(state.layer)
    })
    state.bar?.querySelectorAll("[data-draw-action='undo'], [data-draw-action='clear']").forEach((button) => {
      button.disabled = state.strokes.length === 0
    })
  }

  stopRouteDrawing({ cancel = false } = {}) {
    const state = this.routeDraw
    if (!state) return
    this.routeDraw = null

    document.removeEventListener("pointerdown", state.onPointerDown, true)
    document.removeEventListener("pointermove", state.onPointerMove, true)
    document.removeEventListener("pointerup", state.onPointerUp, true)
    document.removeEventListener("pointercancel", state.onPointerUp, true)
    // Keep click swallowing alive for one tick so the final tap isn't handled by the map.
    setTimeout(() => {
      document.removeEventListener("click", state.onClick, true)
      document.removeEventListener("dblclick", state.onClick, true)
    }, 50)

    state.bar?.remove()
    state.layer.remove()
    state.container.classList.remove("map--route-draw", "map--route-draw-pen")
    state.container.style.touchAction = state.saved.touchAction
    const restore = (handler, enabled) => { if (enabled) handler.enable() }
    restore(this.map.dragging, state.saved.dragging)
    restore(this.map.touchZoom, state.saved.touchZoom)
    restore(this.map.doubleClickZoom, state.saved.doubleClickZoom)
    restore(this.map.boxZoom, state.saved.boxZoom)

    if (cancel) {
      state.onCancel?.()
    } else {
      state.onDone?.(this.simplifyDrawnStrokes(state.strokes))
    }
  }

  // Round to ~1 m and cap total points so the payload stays small.
  simplifyDrawnStrokes(strokes, maxPoints = 800) {
    const cleaned = strokes
      .map((stroke) => stroke.map(([lng, lat]) => [Number(lng.toFixed(5)), Number(lat.toFixed(5))]))
      .map((stroke) => stroke.filter((pt, i, arr) => i === 0 || pt[0] !== arr[i - 1][0] || pt[1] !== arr[i - 1][1]))
      .filter((stroke) => stroke.length >= 2)
    const total = cleaned.reduce((sum, stroke) => sum + stroke.length, 0)
    if (total <= maxPoints) return cleaned

    const ratio = maxPoints / total
    return cleaned.map((stroke) => {
      const target = Math.max(2, Math.floor(stroke.length * ratio))
      if (stroke.length <= target) return stroke
      const step = (stroke.length - 1) / (target - 1)
      return Array.from({ length: target }, (_, i) => stroke[Math.round(i * step)])
    })
  }

  openProblemReport(event) {
    event?.preventDefault()
    const trigger = this.element.querySelector("#map-problem-report-dialog-root")
    trigger?.click()
    // Dialog content is cloned from a <template>; prefill after Stimulus connects.
    requestAnimationFrame(() => {
      const form = document.querySelector("[data-controller='ruby-ui--dialog'] [data-controller~='problem-report']")
      const reportCtrl = form && this.application.getControllerForElementAndIdentifier(form, "problem-report")
      reportCtrl?.open?.()
    })
  }

  openShare(event) {
    event?.preventDefault()
    this.writeShareUrl()
    const trigger = this.element.querySelector("#map-share-dialog-root")
    if (!trigger) return
    trigger.click()
    // Dialog content is cloned from a <template>; fill the URL after Stimulus connects.
    requestAnimationFrame(() => {
      const input = document.querySelector("[data-controller='ruby-ui--dialog'] [data-share-url]")
      if (!input) return
      const url = this.shareUrl()
      input.value = url
      const status = document.querySelector("[data-controller='ruby-ui--dialog'] [data-share-status]")
      if (status) status.textContent = ""
      const copyButton = document.querySelector("[data-controller='ruby-ui--dialog'] #map-share-copy")
      copyButton?.addEventListener("click", () => this.copyShareUrl(url))
      input.focus()
      input.select()
    })
  }

  shareUrl() {
    return this.map
      ? `${window.location.origin}${this.shareUrlPath({ share: true })}`
      : window.location.href
  }

  selectCategory(event) {
    const button = event.currentTarget
    const category = button.dataset.category
    if (!category) return

    this.activeCategory = category

    this.categoryChipTargets.forEach((chip) => {
      const active = chip.dataset.category === category
      chip.classList.toggle("layer-category-chip--active", active)
      chip.setAttribute("aria-selected", active.toString())
    })

    this.filterLayers()
  }

  initializeCategoryFilter() {
    if (!this.hasCategoryChipTarget) return

    const chipsRoot = this.categoryChipTargets[0]?.closest(".layer-category-chips")
    const defaultCategory = chipsRoot?.dataset.defaultCategory ||
      this.categoryChipTargets[0]?.dataset.category

    if (!defaultCategory) return

    this.activeCategory = defaultCategory
    this.categoryChipTargets.forEach((chip) => {
      const active = chip.dataset.category === defaultCategory
      chip.classList.toggle("layer-category-chip--active", active)
      chip.setAttribute("aria-selected", active.toString())
    })
    this.filterLayers()
  }

  invalidateMapSize() {
    if (!this.map) return

    requestAnimationFrame(() => this.map.invalidateSize(true))
  }

  syncPanelToggleState(panel) {
    const control = panel?.querySelector('[aria-controls="map-layers-panel-body"]')
    if (!control) return

    const collapsed = panel.classList.contains("map-ui-panel--collapsed")
    const label = collapsed ? this.t("panel.expand") : this.t("panel.collapse")

    control.setAttribute("aria-expanded", (!collapsed).toString())
    control.setAttribute("aria-label", label)
  }

  syncPanelToggleStates() {
    if (this.hasLayersPanelTarget) this.syncPanelToggleState(this.layersPanelTarget)
  }

  filterLayers(event) {
    if (!this.hasLayerSearchInputTarget) return
    // IME composition (拼音／注音) fires input with intermediate Latin/Zhuyin
    // that can trip the 2-char floor before a single CJK char commits — skip
    // until compositionend.
    if (event?.isComposing) return

    const rawQuery = this.normalizeSearchQuery(this.layerSearchInputTarget.value)
    // Single-character queries match thousands of bus rows and hydrate every
    // bucket; wait for two graphemes (same floor as stop search for CJK).
    const hasQuery = this.layerSearchQueryReady(rawQuery)
    const query = hasQuery ? rawQuery : ""
    const tokens = hasQuery ? query.split(" ").filter(Boolean) : []
    const category = this.activeCategory
    const mode = this.transportMode || "rail"
    const busFilters = mode === "bus" ? this.busFilterState() : {}
    // City alone only hides other city folds; the rest drill into route rows.
    const narrowBusFilter = Boolean(busFilters.operator || busFilters.type || busFilters.color)

    if (this.hasLayerSearchClearTarget) {
      this.layerSearchClearTarget.classList.toggle(
        "hidden",
        this.layerSearchInputTarget.value.length === 0
      )
    }

    // Incomplete query (1 grapheme) keeps the same effective filter as empty —
    // don't re-walk thousands of layer rows / fold groups on every keystroke.
    const signature = [
      query,
      mode,
      category || "",
      busFilters.city || "",
      busFilters.operator || "",
      busFilters.type || "",
      busFilters.color || ""
    ].join("\0")
    if (signature === this._filterLayersSignature) return
    this._filterLayersSignature = signature

    let visibleItemCount = 0

    if (mode === "bus" && (hasQuery || narrowBusFilter)) {
      this.hydrateBusBucketsMatching(tokens, busFilters).then((hydrated) => {
        if (hydrated > 0) {
          this._filterLayersSignature = null
          this.filterLayers()
        }
      })
    }

    this.layerSearchItemTargets.forEach((item) => {
      const text = this.normalizeSearchQuery(item.dataset.searchText || "")
      const itemCategory = item.dataset.category || ""
      const itemMode = this.transportModeForCategory(itemCategory)
      const modeMatch = itemMode === mode
      // Within rail, sub-chips filter further; ferry/flight/bus are single-mode lists.
      const categoryMatch = mode !== "rail" || !category || itemCategory === category
      const textMatch = !hasQuery || tokens.every((token) => text.includes(token))
      const filterMatch = itemCategory !== "bus" ||
        this.busRouteMatchesFilters(this.findRoute(item.dataset.routeId), busFilters)
      const match = modeMatch && categoryMatch && textMatch && filterMatch

      item.classList.toggle("hidden", !match)
      if (match) visibleItemCount += 1
    })

    this.layerSearchGroupTargets.forEach((group) => {
      const groupText = this.normalizeSearchQuery(group.dataset.searchText || "")
      const groupCategory = group.dataset.category || ""
      const groupMode = this.transportModeForCategory(groupCategory)
      const modeMatch = groupMode === mode
      const categoryMatch = mode !== "rail" || !category || groupCategory === category
      const groupMatch = hasQuery && tokens.every((token) => groupText.includes(token))
      const childMatch = Array.from(
        group.querySelectorAll("[data-map-target=\"layerSearchItem\"]")
      ).some((item) => !item.classList.contains("hidden"))
      const cityMatch = groupCategory !== "bus" || this.busCityMatches(group.dataset.busCity, busFilters.city)
      const contentMatch = narrowBusFilter && groupCategory === "bus"
        ? childMatch
        : (!hasQuery || groupMatch || childMatch)
      const visible = modeMatch && categoryMatch && cityMatch && contentMatch
      const drilling = hasQuery || (narrowBusFilter && groupCategory === "bus")

      group.classList.toggle("hidden", !visible)

      if (group.dataset.controller?.includes("ruby-ui--collapsible")) {
        if (visible && drilling && (groupMatch || childMatch)) {
          this.expandLayerSearchGroup(group)
        } else if (!drilling) {
          // Flight (and ferry, if folded) catalogs are short — keep folds open
          // so switching to the mode shows routes without a second expand click.
          if ((mode === "flight" || mode === "ferry") && visible) {
            this.expandLayerSearchGroup(group)
          } else {
            this.collapseLayerSearchGroup(group)
          }
        }
      }
    })

    this.scheduleStopSearch()

    const busCategoryOpen = mode === "bus" && !hasQuery && !narrowBusFilter
    const stopSearchPending = Boolean(this.stopSearchTimer) ||
      (Boolean(this.stopSearchKey) && !this.stopSearchSettled)
    const showEmpty = visibleItemCount === 0 &&
      (hasQuery || Boolean(category) || mode === "bus") &&
      !busCategoryOpen &&
      !(this.stopSearchHitCount > 0) &&
      !stopSearchPending

    if (this.hasLayerSearchEmptyTarget) {
      this.layerSearchEmptyTarget.classList.toggle("hidden", !showEmpty)
    }
  }

  changeBusFilter(event) {
    if (event?.currentTarget?.dataset.busFilter === "city") this.syncBusOperatorOptions()
    this.filterLayers()
  }

  busFilterState() {
    const state = { city: "", operator: "", type: "", color: "" }
    if (!this.hasBusFilterTarget) return state

    this.busFilterTargets.forEach((select) => {
      const kind = select.dataset.busFilter
      if (kind in state) state[kind] = select.value || ""
    })
    return state
  }

  syncBusOperatorOptions() {
    const city = this.busFilterState().city
    const select = this.busFilterTargets.find((target) => target.dataset.busFilter === "operator")
    if (!select) return

    Array.from(select.options).forEach((option) => {
      if (!option.value) return
      const cities = String(option.dataset.cities || "").split(" ")
      const available = !city || cities.includes(city)
      option.hidden = !available
      option.disabled = !available
    })
    if (select.selectedOptions[0]?.disabled) select.value = ""
  }

  busCityMatches(groupCity, city) {
    if (!city || !groupCity) return true
    if (groupCity === "GreaterTaipei") return city === "Taipei" || city === "NewTaipei"
    return groupCity === city
  }

  busRouteMatchesFilters(route, filters = {}) {
    if (!filters.city && !filters.operator && !filters.type && !filters.color) return true
    if (!route) return false
    if (filters.city && route.city_id !== filters.city) return false
    if (filters.operator && route.operator !== filters.operator && route.operator_2 !== filters.operator) return false
    if (filters.type && !this.busRouteTypes(route).includes(filters.type)) return false
    if (filters.color && this.busRouteColorSeries(route) !== filters.color) return false
    return true
  }

  busRouteType(route) {
    return this.busRouteTypes(route)[0] || "general"
  }

  // New Taipei cross-district trunks stay 一般路線 and also match 幹線.
  busRouteTypes(route) {
    if (route?.city_id === "InterCity") return [ "intercity" ]

    const ref = String(route?.ref || route?.name || "")
    const types = []
    if (ref.includes("幹線") || this.busNewTaipeiTrunkRoute(ref, route?.city_id)) types.push("trunk")
    if (ref.includes("快") && !this.busNewTaipeiTrunkRoute(ref, route?.city_id)) types.push("express")
    if (/^小\d|小巴|小黃|小公車/.test(ref)) types.push("minibus")
    if (/通勤|接駁|專車|先導/.test(ref) && !this.busNewTaipeiTrunkRoute(ref, route?.city_id)) {
      types.push("shuttle")
    }
    // Numbered / color NT trunks remain browsable as 一般路線 under 一般公車.
    if (types.length === 0 || this.busNewTaipeiTrunkRoute(ref, route?.city_id)) {
      if (!types.includes("general")) types.push("general")
    }
    return types.length > 0 ? types : [ "general" ]
  }

  busRouteColorSeries(route) {
    const first = String(route?.ref || "").trim().charAt(0)
    if (first === "桔") return "橘"
    return "紅藍綠棕橘黃".includes(first) && first ? first : null
  }

  clearLayerSearch() {
    if (!this.hasLayerSearchInputTarget) return

    this.layerSearchInputTarget.value = ""
    this.filterLayers()
    this.layerSearchInputTarget.focus()
  }

  layerSearchQueryReady(query) {
    const compact = String(query || "").trim().toLowerCase().replace(/\s+/g, "").replace(/臺/g, "台")
    return [ ...compact ].length >= 2
  }

  stopQueryReady(query) {
    const compact = String(query || "").trim().toLowerCase().replace(/\s+/g, "").replace(/臺/g, "台")
    if ([ ...compact ].length < 2) return false
    if (/^[a-z0-9]+$/.test(compact) && compact.length < 3) return false
    return true
  }

  scheduleStopSearch() {
    if (!this.hasLayerSearchInputTarget) return

    // Bus stops/places belong to the bus page; every other page only searches
    // its own routes and content (stations, ports, airports, bike stations).
    if (this.transportMode !== "bus") {
      if (this.stopSearchKey || this.stopSearchHitCount) this.clearStopSearch()
      return
    }

    const query = this.layerSearchInputTarget.value.trim()
    const city = this.busFilterState().city || ""
    if (!this.stopQueryReady(query)) {
      this.clearStopSearch()
      return
    }

    const key = `${query}\0${city}`
    if (key === this.stopSearchKey && (this.stopSearchSettled || this.stopSearchTimer || this.stopSearchAbort)) return

    if (this.stopSearchTimer) clearTimeout(this.stopSearchTimer)
    this.stopSearchKey = key
    this.stopSearchSettled = false
    this.stopSearchTimer = setTimeout(() => {
      this.stopSearchTimer = null
      this.fetchStopSearch(query, city, key)
    }, 180)
  }

  clearStopSearch() {
    if (this.stopSearchTimer) clearTimeout(this.stopSearchTimer)
    this.stopSearchTimer = null
    this.stopSearchAbort?.abort()
    this.stopSearchAbort = null
    this.stopSearchKey = ""
    this.stopSearchSettled = false
    this.stopSearchHitCount = 0
    this.stopSearchHits = []
    this.hideStopSearch()
  }

  hideStopSearch() {
    if (!this.hasStopSearchTarget) return
    this.stopSearchTarget.classList.add("hidden")
    this.stopSearchTarget.hidden = true
    if (this.hasStopSearchListTarget) this.stopSearchListTarget.replaceChildren()
    this.layerSearchInputTarget?.setAttribute("aria-expanded", "false")
  }

  focusStopSearch(event) {
    const button = this.hasStopSearchListTarget
      ? this.stopSearchListTarget.querySelector(".stop-search__item")
      : null
    if (!button) return
    event.preventDefault()
    button.focus()
  }

  async fetchStopSearch(query, city, key) {
    this.stopSearchAbort?.abort()
    const controller = new AbortController()
    this.stopSearchAbort = controller
    this.renderStopSearchStatus(this.t("bus.stop_search_loading"))

    try {
      const params = new URLSearchParams({ q: query })
      if (city) params.set("city_id", city)
      const response = await fetch(`/api/bus_stops?${params}`, { signal: controller.signal })
      if (this.stopSearchKey !== key) return
      if (!response.ok) throw new Error(`stop search ${response.status}`)
      const data = await response.json()
      const stops = Array.isArray(data.stops) ? data.stops : []
      const places = Array.isArray(data.places) ? data.places : []
      this.stopSearchHits = stops
      this.stopSearchHitCount = stops.length + places.length
      this.stopSearchSettled = true
      this.renderStopSearchResults(stops, places)
      this._filterLayersSignature = null
      this.filterLayers()
    } catch (error) {
      if (error?.name === "AbortError") return
      if (this.stopSearchKey !== key) return
      console.warn("Failed to search bus stops", error)
      this.stopSearchHits = []
      this.stopSearchHitCount = 0
      this.stopSearchSettled = true
      this.hideStopSearch()
      this._filterLayersSignature = null
      this.filterLayers()
    }
  }

  renderStopSearchStatus(text) {
    if (!this.hasStopSearchTarget || !this.hasStopSearchListTarget) return
    this.bindStopSearchKeys()
    const status = document.createElement("li")
    status.className = "stop-search__status"
    status.textContent = text
    this.stopSearchListTarget.replaceChildren(status)
    this.stopSearchTarget.classList.remove("hidden")
    this.stopSearchTarget.hidden = false
    this.layerSearchInputTarget?.setAttribute("aria-expanded", "true")
  }

  renderStopSearchResults(stops, places = []) {
    if (!this.hasStopSearchTarget || !this.hasStopSearchListTarget) return
    this.stopSearchListTarget.replaceChildren()
    if (!stops.length && !places.length) {
      this.hideStopSearch()
      return
    }

    this.bindStopSearchKeys()
    stops.forEach((stop) => this.appendStopSearchItem(stop))
    if (places.length) {
      const heading = document.createElement("li")
      heading.className = "stop-search__status"
      heading.textContent = this.t("bus.stop_search_places")
      this.stopSearchListTarget.append(heading)
      places.forEach((place) => this.appendStopSearchItem(place))
    }
    this.stopSearchTarget.classList.remove("hidden")
    this.stopSearchTarget.hidden = false
    this.layerSearchInputTarget?.setAttribute("aria-expanded", "true")
  }

  appendStopSearchItem(stop) {
    const button = document.createElement("button")
    button.type = "button"
    button.className = "stop-search__item"
    button.setAttribute("role", "option")
    const name = document.createElement("span")
    name.className = "stop-search__name"
    name.textContent = stop.label || stop.name || ""
    button.append(name)
    const metaText = stop.kind === "place"
      ? (stop.city || "")
      : [ stop.area || stop.city, stop.place ].filter(Boolean).join(" · ")
    if (metaText) {
      const meta = document.createElement("span")
      meta.className = "stop-search__meta"
      meta.textContent = metaText
      button.append(meta)
    }
    button.addEventListener("click", () => this.selectSearchedStop(stop))
    const item = document.createElement("li")
    item.append(button)
    this.stopSearchListTarget.append(item)
  }

  bindStopSearchKeys() {
    if (this.stopSearchKeysBound || !this.hasStopSearchListTarget) return
    this.stopSearchKeysBound = true
    this.stopSearchListTarget.addEventListener("keydown", (event) => {
      if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return
      const buttons = [ ...this.stopSearchListTarget.querySelectorAll(".stop-search__item") ]
      const index = buttons.indexOf(document.activeElement)
      const next = buttons[index + (event.key === "ArrowDown" ? 1 : -1)]
      if (!next) return
      event.preventDefault()
      next.focus()
    })
  }

  async selectSearchedStop(stop) {
    if (!stop) return
    if (this.element.classList.contains("map-split-layout--layers-open")) this.closeMobileLayers()

    const lat = Number(stop.lat)
    const lon = Number(stop.lon)
    const isPlace = stop.kind === "place" || (!stop.group_id && !stop.stop_uid)

    if (!isPlace) {
      this.openSearchedBusStop(stop)
    } else {
      this.clearBusStopGroupHighlight()
    }

    if (!this.map || !Number.isFinite(lat) || !Number.isFinite(lon)) return

    const latlng = [ lat, lon ]
    this.map.setView(latlng, Math.max(this.map.getZoom() || 0, isPlace ? 16 : 17), { animate: true })
    this.highlightBusStopGroup(latlng)
  }

  openSearchedBusStop(stop) {
    this.ensureExploreUi()
    const panel = this.stationBoardEl
    if (!panel) return
    panel.hidden = false
    this.clearBusStopGroupHighlight()

    const feature = {
      type: "Feature",
      properties: {
        name: stop.name,
        name_en: stop.name_en,
        station_id: stop.station_id || null,
        platform: stop.platform || null,
        platform_en: stop.platform_en || null,
        ref: stop.stop_uid,
        city_id: stop.city_id,
        city_ids: Array.isArray(stop.city_ids) ? stop.city_ids : [],
        group_id: stop.group_id
      },
      geometry: { type: "Point", coordinates: [ Number(stop.lon), Number(stop.lat) ] }
    }
    this.openBusStopPanel(feature, null, stop.label || stop.name)
  }

  expandLayerSearchGroup(group) {
    const collapsible = this.application.getControllerForElementAndIdentifier(
      group,
      "ruby-ui--collapsible"
    )
    if (collapsible) collapsible.openValue = true
  }

  collapseLayerSearchGroup(group) {
    const collapsible = this.application.getControllerForElementAndIdentifier(
      group,
      "ruby-ui--collapsible"
    )
    if (collapsible) collapsible.openValue = false
  }

  normalizeSearchQuery(value) {
    return value.trim().toLowerCase().replace(/\s+/g, " ")
  }

  stopCheckboxEvent(event) {
    event.stopPropagation()
  }

  async selectRoute(event) {
    const routeId = event.params.routeId
    if (!routeId) return

    event.preventDefault?.()
    if (this.element.classList.contains("map-split-layout--layers-open")) this.closeMobileLayers()
    await this.openRouteDetail(routeId)
  }

  syncRouteSelectionUI() {
    this.updateBusDepots()
    // Focused bus route pages keep stop dots even when zoomed out.
    this.syncStationMarkerVisibility()
    if (!this.hasLayerSearchItemTarget) return

    this.layerSearchItemTargets.forEach((item) => {
      const routeId = item.dataset.routeId
      const selected = Boolean(routeId) && routeId === this.selectedRouteId

      item.classList.toggle("route-search-item--selected", selected)
      item.setAttribute("aria-current", selected ? "true" : "false")
    })
  }

  async displayRouteStops(routeId) {
    if (!this.hasRouteStopsListTarget) return

    const route = this.findRoute(routeId)
    const flightRoute = this.routeIsFlight(routeId)

    // Flights have no stop list / official route map — open schedule details only.
    if (flightRoute) {
      this.openRouteStopsPanel()
      this.syncRouteInspectorModeLabels(route)
      if (this.hasRouteStopsTitleTarget) {
        this.routeStopsTitleTarget.textContent = this.routeDisplayName(route) || ""
      }
      if (this.hasRouteStopsMetaTarget) this.routeStopsMetaTarget.textContent = ""
      if (this.hasRouteStopsListTarget) this.routeStopsListTarget.replaceChildren()
      if (this.hasRouteStopsEmptyTarget) this.routeStopsEmptyTarget.classList.add("hidden")
      this.applyRouteViewMode("details")
      return
    }

    let sections = []

    if (this.hasRouteStopsEmptyTarget) this.routeStopsEmptyTarget.classList.add("hidden")
    if (this.hasRouteStopsMetaTarget) {
      this.routeStopsMetaTarget.textContent = this.t("stops.loading")
    }
    this.showRouteStopsLoading(routeId)
    this.openRouteStopsPanel()

    try {
      sections = await this.collectStationsForRoute(routeId)
    } catch (error) {
      console.error("Failed to load stations for route", routeId, error)
    }

    this.renderRouteStopsPanel(route, sections)
    this.syncOfficialMap(route)
    this.applyRouteViewMode(this.routeViewMode || "map")
  }

  showRouteStopsLoading(routeId = this.selectedRouteId) {
    if (!this.hasRouteStopsListTarget) return

    const loading = document.createElement("li")
    loading.className = "route-stops__loading px-3 py-6 text-center text-sm text-muted-foreground"
    loading.textContent = this.routeIsFlight(routeId)
      ? this.t("stops.airport_loading")
      : this.t("stops.loading")
    this.routeStopsListTarget.replaceChildren(loading)
  }

  openRouteStopsPanel() {
    if (this.hasRouteBrowserTarget) {
      this.routeBrowserTarget.classList.toggle("route-browser--stops-open", true)
    }

    if (this.hasRouteStopsPanelTarget) {
      const panel = this.routeStopsPanelTarget
      panel.classList.remove("hidden")
      panel.classList.add("flex")
      this.enableFloatingDrag(panel, ".route-inspector__handle")
      this.clampFloatingPanel(panel)
    }
  }

  // Drag a floating panel by its header; double-click the header to dock it back.
  enableFloatingDrag(panel, handleSelector) {
    if (!panel || panel.dataset.floatingDrag) return
    panel.dataset.floatingDrag = "true"

    panel.addEventListener("pointerdown", (event) => {
      if (event.button !== 0) return
      // Street View is a bottom sheet on phones — don't free-drag it.
      if (
        panel.classList.contains("map-street-view-panel") &&
        window.matchMedia("(max-width: 767px)").matches
      ) return
      const handle = event.target.closest?.(handleSelector)
      if (!handle || !panel.contains(handle)) return
      if (event.target.closest("button, a, input, select, textarea, [role='tab']")) return

      const container = panel.offsetParent || panel.parentElement
      if (!container) return
      const containerRect = container.getBoundingClientRect()
      const panelRect = panel.getBoundingClientRect()
      const offsetX = event.clientX - panelRect.left
      const offsetY = event.clientY - panelRect.top

      event.preventDefault()
      handle.setPointerCapture?.(event.pointerId)
      panel.classList.add("is-dragging")

      const onMove = (moveEvent) => {
        this.placeFloatingPanel(
          panel,
          moveEvent.clientX - offsetX - containerRect.left,
          moveEvent.clientY - offsetY - containerRect.top
        )
      }
      const onUp = () => {
        panel.classList.remove("is-dragging")
        handle.removeEventListener("pointermove", onMove)
        handle.removeEventListener("pointerup", onUp)
        handle.removeEventListener("pointercancel", onUp)
      }
      handle.addEventListener("pointermove", onMove)
      handle.addEventListener("pointerup", onUp)
      handle.addEventListener("pointercancel", onUp)
    })

    panel.addEventListener("dblclick", (event) => {
      const handle = event.target.closest?.(handleSelector)
      if (!handle || event.target.closest("button, a, [role='tab']")) return
      ;[ "left", "top", "right", "bottom" ].forEach((side) => panel.style.removeProperty(side))
      delete panel.dataset.floated
    })
  }

  placeFloatingPanel(panel, left, top) {
    const container = panel.offsetParent || panel.parentElement
    if (!container) return
    const keepVisible = 48
    const maxLeft = container.clientWidth - keepVisible
    const minLeft = keepVisible - panel.offsetWidth
    const maxTop = container.clientHeight - keepVisible
    panel.style.left = `${Math.round(Math.min(Math.max(left, minLeft), maxLeft))}px`
    panel.style.top = `${Math.round(Math.min(Math.max(top, 0), maxTop))}px`
    panel.style.right = "auto"
    panel.style.bottom = "auto"
    panel.dataset.floated = "true"
  }

  clampFloatingPanel(panel) {
    if (!panel?.dataset.floated) return
    this.placeFloatingPanel(panel, panel.offsetLeft, panel.offsetTop)
  }

  switchRouteView(event) {
    this.applyRouteViewMode(event.params.view || "map")
  }

  applyRouteViewMode(mode) {
    const flightRoute = this.routeIsFlight(this.selectedRouteId)
    const views = flightRoute
      ? [ "details" ]
      : (this.hasRouteDetailsPanelTarget ? [ "official", "details" ] : [ "official" ])
    this.routeViewMode = views.includes(mode) ? mode : (flightRoute ? "details" : "map")
    if (this.hasRouteStopsPanelTarget) this.routeStopsPanelTarget.dataset.routeView = this.routeViewMode
    if (this.hasRouteDetailsPanelTarget) {
      const showDetails = this.routeViewMode === "details"
      if (this.hasRouteStopsListTarget) {
        this.routeStopsListTarget.classList.toggle(
          "hidden",
          flightRoute || this.routeViewMode !== "map"
        )
      }
      this.routeDetailsPanelTarget.classList.toggle("hidden", !showDetails)
      if (showDetails) this.renderRouteDetailsTab(this.findRoute(this.selectedRouteId))
    }

    if (this.hasRouteViewTabTarget) {
      this.routeViewTabTargets.forEach((tab) => {
        const view = tab.dataset.view
        const allowed = flightRoute ? view === "details" : true
        tab.hidden = !allowed
        tab.classList.toggle("hidden", !allowed)
        const selected = allowed && view === this.routeViewMode
        tab.setAttribute("aria-selected", selected ? "true" : "false")
        tab.classList.toggle("bg-background", selected)
        tab.classList.toggle("text-foreground", selected)
        tab.classList.toggle("shadow-xs", selected)
        tab.classList.toggle("text-muted-foreground", !selected)
      })
    }

    const showOfficial = !flightRoute && this.routeViewMode === "official"
    const showMap = !flightRoute && this.routeViewMode === "map"

    // Stops stay visible with either map or official schematic (not for flights).
    if (this.hasRouteStopsSectionTarget) {
      this.routeStopsSectionTarget.classList.remove("hidden")
      this.routeStopsSectionTarget.classList.add("flex")
    }

    if (this.hasRouteMapSectionTarget) {
      this.routeMapSectionTarget.classList.toggle("hidden", !showMap)
    }

    if (this.hasRouteOfficialPanelTarget) {
      const route = this.findRoute(this.selectedRouteId)
      const canShowOfficial = !flightRoute && (
        Boolean(route?.official_map_url) ||
        Boolean(route?.city_id) ||
        this.hasRouteMapSectionTarget ||
        this.routeIsFerry(route?.id)
      )
      this.routeOfficialPanelTarget.classList.toggle("hidden", !(showOfficial && canShowOfficial))
      this.routeOfficialPanelTarget.classList.toggle("flex", showOfficial && canShowOfficial)
    }

    if (this.hasRouteStopsPanelTarget) {
      // Keep the inspector open for any selected route (rail or bus). The old
      // city_id-only guard immediately hid stops after displayRouteStops().
      const keepPanel = Boolean(this.selectedRouteId) || this.hasRouteMapSectionTarget
      this.routeStopsPanelTarget.classList.toggle("hidden", !keepPanel)
      this.routeStopsPanelTarget.classList.toggle("flex", keepPanel)
    }

    if (showMap && this.map) {
      requestAnimationFrame(() => this.map.invalidateSize())
    }
    this.syncRouteArrivalsPolling()
  }

  syncOfficialMap(route) {
    const url = route?.official_map_url
    const imageUrl = this.officialMapImageUrl(url)
    const linkUrl = url || null
    const schematic = !imageUrl && this.routeIsFerry(route?.id)
      ? this.renderFerryRouteSchematic(route)
      : false

    if (this.hasRouteOfficialLinkTarget) {
      this.routeOfficialLinkTarget.classList.toggle("hidden", !linkUrl || schematic)
      if (linkUrl && !schematic) {
        this.routeOfficialLinkTarget.href = linkUrl
      } else {
        this.routeOfficialLinkTarget.removeAttribute("href")
      }
    }

    if (this.hasRouteOfficialImageTarget) {
      this.routeOfficialImageTarget.hidden = !imageUrl
      if (imageUrl) {
        this.routeOfficialImageTarget.src = imageUrl
        this.routeOfficialImageTarget.alt = this.routeDisplayName(route) || ""
      } else {
        this.routeOfficialImageTarget.removeAttribute("src")
      }
    }

    if (this.hasRouteOfficialSchematicTarget) {
      this.routeOfficialSchematicTarget.classList.toggle("hidden", !schematic)
      this.routeOfficialSchematicTarget.setAttribute("aria-hidden", schematic ? "false" : "true")
      if (!schematic) this.routeOfficialSchematicTarget.replaceChildren()
    }

    if (this.hasRouteOfficialEmptyTarget) {
      // Show empty hint when we have no displayable image or schematic.
      this.routeOfficialEmptyTarget.classList.toggle("hidden", Boolean(imageUrl || schematic))
    }

    const source = this.hasRouteOfficialSourceTarget
      ? this.routeOfficialSourceTarget
      : this.routeOfficialPanelTarget?.querySelector(".route-official-panel__source")
    if (source) {
      source.classList.toggle("hidden", !(imageUrl || schematic))
      if (schematic) source.textContent = this.t("route.schematic_source")
      else if (imageUrl) source.textContent = this.t("route.official_map_source") || source.textContent
    }
  }

  // Ferry lines rarely publish a TDX-style schematic image. Draw the loaded
  // track (or fetch it) so the 路線圖 tab shows an actual route diagram.
  renderFerryRouteSchematic(route) {
    if (!this.hasRouteOfficialSchematicTarget || !route?.id) return false

    const lines = this.vehicleTracksFor(route.id).filter((line) => Array.isArray(line) && line.length >= 2)
    if (!lines.length) {
      // Layer may still be loading; try again once the GeoJSON is cached.
      const file = route.file || route.url
      if (!file) return false
      this.fetchGeoJSON(file).then((data) => {
        if (this.selectedRouteId !== route.id) return
        this.cacheRouteTracks(route.id, data)
        if (this.routeViewMode === "official") this.syncOfficialMap(route)
      }).catch(() => {})
      return false
    }

    // GeoJSON LineString coordinates are [lng, lat].
    const points = lines.flat()
    let minLat = Infinity
    let maxLat = -Infinity
    let minLng = Infinity
    let maxLng = -Infinity
    points.forEach(([ lng, lat ]) => {
      if (lat < minLat) minLat = lat
      if (lat > maxLat) maxLat = lat
      if (lng < minLng) minLng = lng
      if (lng > maxLng) maxLng = lng
    })
    const pad = 0.08
    const width = Math.max((maxLng - minLng) * (1 + pad * 2), 0.002)
    const height = Math.max((maxLat - minLat) * (1 + pad * 2), 0.002)
    const originLng = minLng - width * pad / (1 + pad * 2)
    const originLat = maxLat + height * pad / (1 + pad * 2)
    const vbW = 320
    const vbH = Math.round(Math.min(280, Math.max(140, vbW * (height / width))))
    const project = ([ lng, lat ]) => {
      const x = ((lng - originLng) / width) * vbW
      const y = ((originLat - lat) / height) * vbH
      return `${x.toFixed(1)},${y.toFixed(1)}`
    }
    const color = route.color || "#0891b2"
    const paths = lines.map((line) => {
      const d = line.map((point, index) => `${index === 0 ? "M" : "L"}${project(point)}`).join(" ")
      return `<path d="${d}" fill="none" stroke="${this.escapeHtml(color)}" stroke-width="3.5" stroke-linecap="round" stroke-linejoin="round"/>`
    }).join("")
    const ends = lines.flatMap((line) => [ line[0], line[line.length - 1] ])
    const dots = ends.map((point) => {
      const [ x, y ] = project(point).split(",")
      return `<circle cx="${x}" cy="${y}" r="4.5" fill="#fff" stroke="${this.escapeHtml(color)}" stroke-width="2"/>`
    }).join("")

    this.routeOfficialSchematicTarget.innerHTML =
      `<svg viewBox="0 0 ${vbW} ${vbH}" class="route-official-panel__schematic-svg" role="img" aria-label="${this.escapeHtml(this.routeDisplayName(route) || "")}">${paths}${dots}</svg>`
    return true
  }

  // Only feed <img> with direct image endpoints — HTML portals (MapOverview etc.) never render.
  officialMapImageUrl(url) {
    const text = String(url || "").trim()
    if (!text) return null
    if (/\.(?:jpe?g|png|gif|webp|pdf)(?:\?|#|$)/i.test(text)) return text
    if (/\/File\/Get\//i.test(text)) return text
    if (/\/strapi\/uploads\//i.test(text)) return text
    // Kinmen uses both /cms/api/.../image and /api/route/.../map/.../image
    if (/\/(?:cms\/)?api\/route\/.+\/(?:map\/.+\/)?image/i.test(text)) return text
    if (/\/cms\/api\/.+\/(?:image|map)/i.test(text)) return text
    if (/\/MISUploadData\/Schematic\//i.test(text)) return text
    if (/\/resources\/PathPic\//i.test(text)) return text
    if (/\/Upload\/LineImages\//i.test(text)) return text
    if (/\/files\/bus\//i.test(text)) return text
    if (/MapOverview|route-map|lineimage\.php|driving-map|routemap\.php/i.test(text)) return null
    return null
  }

  async collectStationsForRoute(routeId) {
    if (routeId === "airport_mrt") {
      return this.collectAirportMrtCommuterStationSections()
    }

    if (routeId === "airport_mrt_express") {
      return this.collectAirportMrtExpressStationSections()
    }

    const manifestRoute = this.findRoute(routeId)
    const routes = this.routesToLoad(routeId)
    const sections = []

    for (const route of routes) {
      const url = route.file || route.url
      if (!url) continue

      const data = await this.fetchGeoJSON(url)
      sections.push(...this.buildStationSectionsFromGeoJSON(data, manifestRoute, routeId))
    }

    return this.mergeStationSections(sections)
  }

  async collectAirportMrtCommuterStationSections() {
    const commuterRoute = this.findRoute("airport_mrt")
    if (!commuterRoute?.file) return []

    const commuterData = await this.fetchGeoJSON(commuterRoute.file)
    return this.buildAirportMrtCommuterStationSections(commuterData)
  }

  async collectAirportMrtExpressStationSections() {
    const expressRoute = this.findRoute("airport_mrt_express")
    if (!expressRoute?.file) return []

    const expressData = await this.fetchGeoJSON(expressRoute.file)
    return this.buildAirportMrtExpressStationSections(expressData)
  }

  buildAirportMrtCommuterStationSections(commuterGeojson) {
    const routeId = "airport_mrt"
    const manifestRoute = this.findRoute(routeId)
    const commuterStations = this.extractPassengerStationFeatures(commuterGeojson, routeId)
    const orderedCommuter = this.sortStationsForRoute(
      commuterStations,
      manifestRoute?.ref,
      commuterGeojson
    )

    return [
      { label: this.t("sections.commuter"), stations: orderedCommuter }
    ].filter((section) => section.stations.length > 0)
  }

  buildAirportMrtExpressStationSections(expressGeojson) {
    const routeId = "airport_mrt_express"
    const expressStations = this.extractPassengerStationFeatures(expressGeojson, routeId)
    const orderedExpress = this.sortAirportMrtExpressStationsForList(expressStations)

    return [
      { label: this.t("sections.express"), stations: orderedExpress }
    ].filter((section) => section.stations.length > 0)
  }

  sortAirportMrtExpressStationsForList(stations) {
    const order = Array.from(AIRPORT_MRT_EXPRESS_STOP_REFS)

    return stations.slice().sort((left, right) => {
      const leftIndex = order.indexOf(this.airportMrtExpressOrderRef(left.ref))
      const rightIndex = order.indexOf(this.airportMrtExpressOrderRef(right.ref))

      if (leftIndex >= 0 && rightIndex >= 0) return leftIndex - rightIndex
      if (leftIndex >= 0) return -1
      if (rightIndex >= 0) return 1

      return this.compareStationRefsOnRoute(left.ref, right.ref, "A")
    })
  }

  airportMrtExpressOrderRef(ref) {
    const parts = this.transferStationRefs(ref)
    return parts.find((part) => AIRPORT_MRT_EXPRESS_STOP_REFS.has(part)) || parts[0] || ref
  }

  buildStationSectionsFromGeoJSON(geojson, manifestRoute, routeId) {
    if (DANHAI_LAYER_IDS.has(manifestRoute?.id)) {
      return this.buildDanhaiStationSections(geojson, routeId, manifestRoute.id)
    }

    if (manifestRoute?.id === "taoyuan_airport_skytrain") {
      return this.buildSkytrainStationSections(geojson, routeId)
    }

    const stations = this.extractPassengerStationFeatures(geojson, routeId)
    if (stations.some((station) => station.direction === 0 || station.direction === 1)) {
      const outbound = stations.filter((station) => station.direction === 0)
      const inbound = stations.filter((station) => station.direction === 1)
      const unlabeled = stations.filter((station) => station.direction !== 0 && station.direction !== 1)
      const sections = []
      if (outbound.length > 0) {
        sections.push({ label: this.t("sections.outbound"), direction: 0, stations: this.sortStationsForRoute(outbound, manifestRoute?.ref, this.geoJSONForDirection(geojson, 0)) })
      }
      if (inbound.length > 0) {
        sections.push({ label: this.t("sections.inbound"), direction: 1, stations: this.sortStationsForRoute(inbound, manifestRoute?.ref, this.geoJSONForDirection(geojson, 1)) })
      }
      if (unlabeled.length > 0) {
        sections.push({ label: null, stations: this.sortStationsForRoute(unlabeled, manifestRoute?.ref, geojson) })
      }

      return sections
    }

    const ordered = this.sortStationsForRoute(stations, manifestRoute?.ref, geojson)

    return [ { label: null, stations: ordered } ]
  }

  buildDanhaiStationSections(geojson, routeId, layerId = routeId) {
    const stations = this.extractPassengerStationFeatures(geojson, routeId)
    const segment = layerId === "danhai_lanhai" ? "lanhai" : "lushan"
    const label = segment === "lanhai" ? this.t("sections.lanhai") : this.t("sections.lushan")
    const segmentStations = stations.filter((station) => !station.segment || station.segment === segment)

    return [ { label, stations: this.sortDanhaiStationsForList(segmentStations, segment) } ]
      .filter((section) => section.stations.length > 0)
  }

  buildSkytrainStationSections(geojson, routeId) {
    const activeStations = this.extractPassengerStationFeatures(geojson, routeId)
    const suspendedStations = this.extractSuspendedStationFeatures(geojson, routeId)

    return [
      { key: "north", label: this.t("sections.skytrain_north"), includeSuspended: false },
      { key: "south", label: this.t("sections.skytrain_south"), includeSuspended: true }
    ].map(({ key, label, includeSuspended }) => {
      const active = activeStations.filter((station) => station.segment === key)
      const suspended = includeSuspended
        ? suspendedStations.filter((station) => station.segment === key)
        : []
      const stations = [ ...active, ...suspended ]

      return { label, stations: this.sortSkytrainStationsForList(stations, key) }
    }).filter((section) => section.stations.length > 0)
  }

  sortSkytrainStationsForList(stations, segment) {
    const order = segment === "north" ? SKYTRAIN_NORTH_STATION_ORDER : SKYTRAIN_SOUTH_STATION_ORDER

    return stations.slice().sort((left, right) => {
      const leftIndex = order.indexOf(left.ref)
      const rightIndex = order.indexOf(right.ref)

      if (leftIndex >= 0 && rightIndex >= 0) return leftIndex - rightIndex
      if (leftIndex >= 0) return -1
      if (rightIndex >= 0) return 1

      return this.compareStationRefsOnRoute(left.ref, right.ref, "ST")
    })
  }

  sortDanhaiStationsForList(stations, segment) {
    const sortKey = (station) => {
      const ref = station.ref
      if (DANHAI_SHARED_STATION_REFS.has(ref)) return parseInt(ref.slice(1), 10)

      if (segment === "lanhai") {
        const lanhaiIndex = DANHAI_LANHAI_STATION_ORDER.indexOf(ref)
        if (lanhaiIndex >= 0) return 10 + lanhaiIndex
      }

      const match = ref.match(/V(\d+)/i)
      return match ? parseInt(match[1], 10) : 99
    }

    return stations.slice().sort((left, right) => sortKey(left) - sortKey(right))
  }

  extractSuspendedStationFeatures(geojson, routeId) {
    return (geojson.features || [])
      .filter((feature) => {
        if (feature.properties?.feature_type !== "station") return false
        if (feature.properties?.passenger_service !== false) return false

        const route = this.findRoute(routeId)
        const ref = feature.properties?.ref || ""

        return this.stationRefMatchesRoute(ref, route?.ref, routeId)
      })
      .map((feature) => {
        const ref = feature.properties?.ref || ""
        const coords = feature.geometry?.coordinates
        const latlng = Array.isArray(coords) && coords.length >= 2
          ? [ coords[1], coords[0] ]
          : null

        if (ref && latlng) this.rememberStationCoords(routeId, ref, latlng)

        return {
          ref,
          name: this.routeStopDisplayName(feature),
          nameEn: feature.properties?.name_en,
          segment: feature.properties?.segment,
          latlng
        }
      })
      .filter((station) => station.ref)
  }

  extractPassengerStationFeatures(geojson, routeId) {
    return (geojson.features || [])
      .filter((feature) => this.isRouteStopListStation(feature, routeId))
      .map((feature) => {
        const ref = feature.properties?.ref || ""
        const coords = feature.geometry?.coordinates
        const latlng = Array.isArray(coords) && coords.length >= 2
          ? [ coords[1], coords[0] ]
          : null

        if (ref && latlng) this.rememberStationCoords(routeId, ref, latlng)

        return {
          ref,
          name: this.routeStopDisplayName(feature),
          nameEn: feature.properties?.name_en,
          segment: feature.properties?.segment,
          direction: feature.properties?.direction,
          platform: feature.properties?.platform,
          // Angle stations already fold the no-passenger note into `name`.
          note: feature.properties?.feature_type === "angle_station" ? null : (feature.properties?.note || null),
          timed_skip: feature.properties?.timed_skip || null,
          latlng
        }
      })
      .filter((station) => station.ref)
  }

  isRouteStopListStation(feature, routeId) {
    if (routeId === "maokong_gondola" && feature.properties?.feature_type === "angle_station") {
      return true
    }

    if (!this.isPassengerStationFeature(feature)) return false

    const route = this.findRoute(routeId)
    const ref = feature.properties?.ref || ""

    return this.stationRefMatchesRoute(ref, route?.ref, routeId)
  }

  stationRefMatchesRoute(stationRef, routeRef, routeId) {
    if (!stationRef) return false
    if (this.findRoute(routeId)?.city_id) return true
    if (this.routeIsFlight(routeId) || this.routeIsFerry(routeId)) return true
    if (!routeRef) return true

    const sortKey = this.stationSortKeyForRoute(stationRef, routeRef)

    if (routeRef === "MG" || routeId === "maokong_gondola") {
      return /^G[1-6]$/i.test(sortKey)
    }

    if (routeRef === "HSR" || routeId === "taiwan_hsr") {
      return /^\d{1,3}$/.test(sortKey)
    }

    if (this.isTraRoute(routeId)) {
      return /^\d{3,4}$/.test(sortKey)
    }

    // Songshan–Xindian / Xiaobitan use zero-padded G01… refs; bare G1–G6 are Maokong.
    if (routeRef === "G") {
      return /^G\d{2}/i.test(sortKey)
    }

    return new RegExp(`^${routeRef}\\d`, "i").test(sortKey)
  }

  routeStopDisplayName(feature) {
    const name = this.featureDisplayName(feature)
    const note = feature.properties?.note

    if (feature.properties?.feature_type === "angle_station" && note) {
      return `${name}${this.t("stops.no_passenger")}`
    }

    if (feature.properties?.passenger_service === false) {
      return `${name}${this.t("stops.suspended")}`
    }

    return name
  }

  isPassengerStationFeature(feature) {
    const type = feature.properties?.feature_type
    if (type === "airport") return true
    if (type === "station") return feature.properties?.passenger_service !== false
    if (type === "angle_station") return feature.properties?.passenger_service !== false

    return false
  }

  rememberStationCoords(routeId, ref, latlng) {
    if (!this.stationCoordsByRouteRef[routeId]) {
      this.stationCoordsByRouteRef[routeId] = {}
    }

    this.stationCoordsByRouteRef[routeId][ref] = latlng
  }

  sortStationsForRoute(stations, routeRef, geojson) {
    const lineStrings = this.routeLineStringsFromGeoJSON(geojson)

    if (lineStrings.length > 0 && this.shouldOrderStationsAlongRoute(routeRef, stations)) {
      return this.sortStationsAlongLineStrings(stations, lineStrings)
    }

    return stations.slice().sort((left, right) => {
      return this.compareStationRefsOnRoute(left.ref, right.ref, routeRef)
    })
  }

  shouldOrderStationsAlongRoute(routeRef, stations) {
    if (!routeRef) return true

    const onRoute = (ref) => this.stationRefMatchesRoute(ref, routeRef, null)

    const onLineCount = stations.filter((station) => onRoute(station.ref)).length
    const offLineCount = stations.length - onLineCount

    if (offLineCount > 0 && onLineCount > 0) return true

    const hasNumericRefs = stations.some((station) => /^\d/.test(station.ref))

    return onLineCount === 0 && !hasNumericRefs
  }

  stationSortKeyForRoute(stationRef, routeRef) {
    if (!stationRef) return ""

    const parts = stationRef.split(";").map((part) => part.trim()).filter(Boolean)
    if (!routeRef) return parts[0] || stationRef

    if (routeRef === "MG") {
      const gondolaPart = parts.find((part) => /^G\d/i.test(part))
      if (gondolaPart) return gondolaPart
    }

    const routePart = parts.find((part) => new RegExp(`^${routeRef}\\d`, "i").test(part))
    if (routePart) return routePart

    if (parts.every((part) => /^\d/.test(part))) return parts[0]

    return parts[0] || stationRef
  }

  compareStationRefsOnRoute(leftRef, rightRef, routeRef) {
    const left = this.stationRefSortKey(this.stationSortKeyForRoute(leftRef, routeRef))
    const right = this.stationRefSortKey(this.stationSortKeyForRoute(rightRef, routeRef))

    for (let index = 0; index < Math.max(left.length, right.length); index += 1) {
      const leftPart = left[index]
      const rightPart = right[index]

      if (leftPart === rightPart) continue
      if (leftPart === undefined) return -1
      if (rightPart === undefined) return 1

      if (typeof leftPart === "number" && typeof rightPart === "number") {
        return leftPart - rightPart
      }

      return String(leftPart).localeCompare(String(rightPart))
    }

    return String(leftRef).localeCompare(String(rightRef))
  }

  sortStationsAlongLineStrings(stations, lineStrings) {
    const primaryLine = lineStrings.reduce((longest, current) => {
      return current.length > longest.length ? current : longest
    }, [])

    return stations.slice().sort((left, right) => {
      if (!left.latlng || !right.latlng) return 0

      const leftIndex = this.chainIndexForPoint(left.latlng[0], left.latlng[1], primaryLine)
      const rightIndex = this.chainIndexForPoint(right.latlng[0], right.latlng[1], primaryLine)
      return leftIndex - rightIndex
    })
  }

  chainIndexForPoint(lat, lon, coordinates) {
    let bestIndex = 0
    let bestDistance = Infinity

    for (let segmentIndex = 0; segmentIndex < coordinates.length - 1; segmentIndex += 1) {
      const start = coordinates[segmentIndex]
      const finish = coordinates[segmentIndex + 1]
      const projection = this.projectLonLatOnSegment(lon, lat, start, finish)
      const index = segmentIndex + projection.progress

      if (projection.distance < bestDistance) {
        bestDistance = projection.distance
        bestIndex = index
      }
    }

    return bestIndex
  }

  projectLonLatOnSegment(px, py, start, finish) {
    const [ x1, y1 ] = start
    const [ x2, y2 ] = finish
    const dx = x2 - x1
    const dy = y2 - y1
    const lengthSquared = (dx * dx) + (dy * dy)

    let progress = 0
    if (lengthSquared > 0) {
      progress = ((px - x1) * dx + (py - y1) * dy) / lengthSquared
      progress = Math.max(0, Math.min(1, progress))
    }

    const projectedX = x1 + (progress * dx)
    const projectedY = y1 + (progress * dy)
    const distance = ((px - projectedX) ** 2) + ((py - projectedY) ** 2)

    return { progress, distance, projectedX, projectedY }
  }

  geoJSONForDirection(geojson, direction) {
    const features = geojson.features || []
    const routes = features.filter((feature) => {
      const value = feature.properties?.direction
      return feature.properties?.feature_type === "route" && value != null && Number(value) === direction
    })
    if (routes.length === 0) return geojson

    return { ...geojson, features: features.filter((feature) => feature.properties?.feature_type !== "route").concat(routes) }
  }

  routeLineStringsFromGeoJSON(geojson) {
    return (geojson.features || [])
      .filter((feature) => feature.properties?.feature_type === "route")
      .map((feature) => feature.geometry?.coordinates)
      .filter((coordinates) => Array.isArray(coordinates) && coordinates.length >= 2)
  }

  mergeStationSections(sections) {
    const merged = []
    const seen = new Set()

    sections.forEach((section) => {
      const stations = []

      section.stations.forEach((station) => {
        const key = this.stationListKey(station)
        if (seen.has(key)) return

        seen.add(key)
        stations.push(station)
      })

      if (stations.length > 0) merged.push({ label: section.label, direction: section.direction, stations })
    })

    return merged
  }

  stationListKey(station) {
    if (station.segment) return `${station.ref}:${station.segment}:${station.direction ?? ""}`

    return `${station.ref}:${station.direction ?? ""}`
  }

  renderRouteStopsPanel(route, sections) {
    if (this.hasRouteStopsPathTarget) {
      const path = this.busBrowsePath(route)
      this.routeStopsPathTarget.textContent = path
      this.routeStopsPathTarget.classList.toggle("hidden", !path)
    }

    const flightRoute = this.routeIsFlight(route?.id)
    this.syncRouteInspectorModeLabels(route)

    if (this.hasRouteStopsTitleTarget) {
      this.routeStopsTitleTarget.textContent = this.routeDisplayName(route) ||
        (flightRoute ? this.t("stops.airport_title_fallback") : this.t("stops.title_fallback"))
    }

    const stationCount = sections.reduce((total, section) => total + section.stations.length, 0)

    if (this.hasRouteStopsMetaTarget) {
      const ref = this.routeRefBadge(route)
      const countLabel = flightRoute
        ? this.t("stops.airport_count", { count: stationCount })
        : this.t("stops.count", { count: stationCount })
      this.routeStopsMetaTarget.textContent = stationCount > 0
        ? `${countLabel}${ref ? ` · ${ref}` : ""}`
        : ""
    }
    this.renderRouteVariants(route)

    if (!this.hasRouteStopsListTarget) return

    this.routeStopsListTarget.replaceChildren()

    if (stationCount === 0) {
      if (this.hasRouteStopsEmptyTarget) {
        this.routeStopsEmptyTarget.dataset.defaultText ||= this.routeStopsEmptyTarget.textContent
        this.routeStopsEmptyTarget.textContent = flightRoute
          ? this.t("stops.airport_empty")
          : this.routeStopsEmptyTarget.dataset.defaultText
        this.routeStopsEmptyTarget.classList.remove("hidden")
      }
      return
    }

    if (this.hasRouteStopsEmptyTarget) this.routeStopsEmptyTarget.classList.add("hidden")

    let sequence = 0
    const tabs = this.routeStopsTabs(sections)
    if (this.routeStopsTabRouteId !== route?.id) {
      this.routeStopsTabRouteId = route?.id
      this.routeStopsTabIndex = 0
      if (this.busDirectionFilter) void this.setBusDirectionFilter(null, null)
    }
    this.routeStopsTabList = tabs
    const activeIndex = tabs ? Math.min(this.routeStopsTabIndex || 0, tabs.length - 1) : 0
    const visibleSections = tabs ? tabs[activeIndex].sections : null
    if (tabs) this.routeStopsListTarget.append(this.buildRouteStopsTabs(tabs, activeIndex))

    sections.forEach((section, index) => {
      // Headings only matter when several sections share the list (去回程).
      if (section.label && (!tabs || tabs.some((tab) => tab.sections.length > 1))) {
        const heading = document.createElement("li")
        heading.className = "route-stops-section-heading"
        heading.textContent = section.label
        if (tabs) {
          heading.dataset.stopsSection = String(index)
          heading.dataset.stopsHeading = "true"
          heading.hidden = !(visibleSections.length > 1 && visibleSections.includes(index))
        }
        this.routeStopsListTarget.append(heading)
      }

      section.stations.forEach((station, stopIndex) => {
        sequence += 1
        const boardingRole = route?.city_id === "InterCity"
          ? (stopIndex === 0 ? "board" : (stopIndex === section.stations.length - 1 ? "alight" : null))
          : null
        const item = this.buildRouteStopItem(route, boardingRole ? { ...station, boarding_role: boardingRole } : station, sequence)
        if (tabs) {
          item.dataset.stopsSection = String(index)
          item.hidden = !visibleSections.includes(index)
        }
        this.routeStopsListTarget.append(item)
      })
    })

    if (route?.city_id) void this.refreshRouteArrivals(route.id)
  }

  // 88 / 88區 / 88副…: the trunk ref plus a non-numeric suffix, same operator area.
  // Compass letters are route identity (0東 ≠ 0南, 63北 ≠ 63南), not variants —
  // except when more place text follows (綠9北新國小 stays under 綠9).
  routeVariantBase(ref) {
    const text = String(ref || "").trim()
    if (!text) return null

    const ring = text.match(/^(\D*\d+(?:東環|西環|環東|環西))(.*)$/u)
    if (ring) return ring[1]

    const compass = text.match(/^(\D*\d+[東西南北])(.*)$/u)
    if (compass && (compass[2] === "" || /^[區副繞延(（]/.test(compass[2]))) {
      return compass[1]
    }

    const match = text.match(/^(\D*\d+)(\D.*)?$/u)
    return match ? match[1] : null
  }

  routeVariants(route) {
    const base = route?.city_id ? this.routeVariantBase(route.ref) : null
    if (!base) return []

    const area = (cityId) => (cityId === "Taipei" || cityId === "NewTaipei" ? "greater_taipei" : cityId)
    const index = this.routeIndex()
    index.variantsByKey ||= (() => {
      const byKey = new Map()
      index.byId.forEach((candidate) => {
        const candidateBase = candidate.city_id ? this.routeVariantBase(candidate.ref) : null
        if (!candidateBase) return
        const key = `${area(candidate.city_id)}|${candidateBase}`
        if (!byKey.has(key)) byKey.set(key, [])
        byKey.get(key).push(candidate)
      })
      return byKey
    })()

    const family = index.variantsByKey.get(`${area(route.city_id)}|${base}`) || []
    if (family.length < 2) return []

    return family.slice().sort((left, right) => {
      const leftMain = left.ref === base
      const rightMain = right.ref === base
      if (leftMain !== rightMain) return leftMain ? -1 : 1
      return this.busCampusSpanRank(left) - this.busCampusSpanRank(right) ||
        String(left.ref).localeCompare(String(right.ref), "zh-Hant") ||
        String(left.name || "").localeCompare(String(right.name || ""), "zh-Hant") ||
        String(left.id).localeCompare(String(right.id))
    })
  }

  renderRouteVariants(route) {
    if (!this.hasRouteStopsMetaTarget) return
    if (!this.routeVariantsEl) {
      this.routeVariantsEl = document.createElement("div")
      this.routeVariantsEl.className = "route-variants"
      this.routeStopsMetaTarget.insertAdjacentElement("afterend", this.routeVariantsEl)
    }

    const variants = this.routeVariants(route)
    this.routeVariantsEl.hidden = variants.length === 0
    this.routeVariantsEl.replaceChildren(...variants.map((variant) => {
      const label = this.routeDisplayName(variant) || variant.ref
      if (variant.id === route.id) {
        const current = document.createElement("span")
        current.className = "route-variants__chip is-active"
        current.setAttribute("aria-current", "true")
        current.textContent = label
        return current
      }

      const link = document.createElement("button")
      link.type = "button"
      link.className = "route-variants__chip"
      link.textContent = label
      link.addEventListener("click", (event) => {
        if (event.button !== 0) return
        event.preventDefault()
        void this.switchToRouteVariant(variant.id)
      })
      return link
    }))
  }

  async switchToRouteVariant(routeId) {
    if (!(await this.previewRoute(routeId))) return
    await this.inspectRoute(routeId)
  }

  routeArrivalsActive() {
    const route = this.findRoute(this.selectedRouteId)
    return Boolean(route?.city_id) && this.routeViewMode === "map" &&
      (!this.hasRouteStopsPanelTarget || !this.routeStopsPanelTarget.classList.contains("hidden"))
  }

  syncRouteArrivalsPolling() {
    if (!this.routeArrivalsActive()) {
      if (this.routeArrivalsTimer) clearInterval(this.routeArrivalsTimer)
      this.routeArrivalsTimer = null
      return
    }
    if (this.routeArrivalsTimer) return
    this.routeArrivalsTimer = setInterval(() => {
      if (!this.routeArrivalsActive()) {
        this.syncRouteArrivalsPolling()
        return
      }
      if (document.hidden || this.routeArrivalsStaleUntil > Date.now()) return
      void this.refreshRouteArrivals(this.selectedRouteId)
    }, 30000)
  }

  async refreshRouteArrivals(routeId) {
    if (!this.hasRouteStopsListTarget) return
    let payload = null
    try {
      const response = await fetch(`/api/bus_route_arrivals?route_id=${encodeURIComponent(routeId)}`)
      if (response.ok) payload = await response.json()
    } catch (_error) {
      payload = null
    }
    if (routeId !== this.selectedRouteId) return
    this.routeArrivalsStaleUntil = payload?.stale || payload?.error ? Date.now() + LIVE_STALE_BACKOFF_MS : 0
    // Hard failure only when the request itself blew up. A payload with
    // error (e.g. brief feed blip) still means "no live ETA", not "could not load"
    // — routes and bus GPS may already be on the map.
    const failed = !payload
    if (!Array.isArray(payload?.stops)) {
      const pending = this.routeStopsListTarget.querySelector('.route-stop-item__eta[data-tone="loading"]')
      if (!pending && !failed && !payload?.error) return
      payload = { stops: [] }
    }

    const byRef = new Map()
    const byUid = new Map()
    const byName = new Map()
    payload.stops.forEach((stop) => {
      byRef.set(`${stop.stop_uid}|${stop.direction}`, stop)
      // 大臺北 blob ETA often omits a reliable direction; StopUIDs still unique.
      if (!byUid.has(stop.stop_uid) || this.routeStopEtaSooner(stop, byUid.get(stop.stop_uid))) {
        byUid.set(stop.stop_uid, stop)
      }
      if (stop.stop_name) byName.set(`${stop.stop_name}|${stop.direction}`, stop)
    })

    this.routeStopsListTarget.querySelectorAll("li[data-stop-ref]").forEach((item) => {
      const direction = item.dataset.stopDirection
      const stop = byRef.get(`${item.dataset.stopRef}|${direction}`) ||
        byUid.get(item.dataset.stopRef) ||
        byName.get(`${item.dataset.stopName}|${direction}`)
      const el = item.querySelector(".route-stop-item__eta")
      if (!el) return
      const { text, tone } = this.routeStopEta(stop, { failed })
      el.textContent = text
      el.dataset.tone = tone
    })
  }

  routeStopEtaSooner(candidate, current) {
    if (!current) return true
    if (candidate?.estimate_seconds == null) return false
    if (current.estimate_seconds == null) return true
    return candidate.estimate_seconds < current.estimate_seconds
  }

  // Never leave a bare "—": say why (no data, not departed, estimated time, off today…).
  routeStopEta(stop, { failed = false } = {}) {
    if (!stop) {
      return {
        text: this.t(failed ? "bus.arrivals_error" : "bus.arrivals_no_data"),
        tone: "none"
      }
    }

    const seconds = stop.estimate_seconds
    if (seconds != null && (stop.status === "normal" || stop.status == null)) {
      if (seconds <= 60) return { text: this.t("bus.arrivals_approaching"), tone: "now" }
      const minutes = Math.round(seconds / 60)
      return { text: this.t("bus.arrivals_minutes", { count: minutes }), tone: minutes <= 3 ? "soon" : "normal" }
    }
    if (stop.status === "not_departed") {
      return {
        text: stop.next_bus_time
          ? this.t("bus.arrivals_next_bus", { time: stop.next_bus_time })
          : this.t("bus.arrivals_not_departed"),
        tone: "idle"
      }
    }
    if (stop.status === "skipped") return { text: this.t("bus.arrivals_skipped"), tone: "idle" }
    if (stop.status === "last_passed") return { text: this.t("bus.arrivals_no_service"), tone: "idle" }
    if (stop.status === "no_service") return { text: this.t("bus.arrivals_off_today"), tone: "idle" }
    if (stop.next_bus_time) {
      return { text: this.t("bus.arrivals_next_bus", { time: stop.next_bus_time }), tone: "idle" }
    }
    return { text: this.t("bus.arrivals_no_data"), tone: "none" }
  }

  // Bus routes: 去回程 (both, default) / 去程 / 回程, which also filters the
  // map. Other multi-section routes get one tab per section.
  routeStopsTabs(sections) {
    if (sections.length < 2 || !sections.every((section) => section.label && section.stations.length > 0)) return null

    const directional = sections.length === 2 && sections[0].direction === 0 && sections[1].direction === 1
    const perSection = sections.map((section, index) => ({ label: section.label, sections: [ index ], direction: section.direction ?? null }))
    if (!directional) return perSection.map((tab) => ({ ...tab, direction: null }))

    return [ { label: this.t("sections.both_directions"), sections: [ 0, 1 ], direction: null }, ...perSection ]
  }

  buildRouteStopsTabs(sections, activeIndex) {
    const item = document.createElement("li")
    item.className = "route-stops-tabs"
    const bar = document.createElement("div")
    bar.className = "route-stops-tabs__bar"
    bar.setAttribute("role", "tablist")

    sections.forEach((section, index) => {
      const tab = document.createElement("button")
      tab.type = "button"
      tab.className = "route-stops-tabs__tab"
      tab.setAttribute("role", "tab")
      tab.setAttribute("aria-selected", index === activeIndex ? "true" : "false")
      tab.textContent = section.label
      tab.addEventListener("click", () => this.selectRouteStopsTab(index))
      bar.append(tab)
    })

    item.append(bar)
    return item
  }

  selectRouteStopsTab(index) {
    if (!this.hasRouteStopsListTarget) return
    const tab = this.routeStopsTabList?.[index]
    if (!tab) return

    this.routeStopsTabIndex = index
    const list = this.routeStopsListTarget
    list.querySelectorAll(".route-stops-tabs__tab").forEach((button, tabIndex) => {
      button.setAttribute("aria-selected", tabIndex === index ? "true" : "false")
    })
    list.querySelectorAll("[data-stops-section]").forEach((item) => {
      const shown = tab.sections.includes(Number(item.dataset.stopsSection))
      item.hidden = item.dataset.stopsHeading ? !(shown && tab.sections.length > 1) : !shown
    })
    list.scrollTop = 0

    const routeId = this.routeStopsTabRouteId
    if (this.findRoute(routeId)?.city_id) void this.setBusDirectionFilter(routeId, tab.direction)
  }

  // Draw only one direction of a bus route (null: both).
  async setBusDirectionFilter(routeId, direction) {
    const previous = this.busDirectionFilter
    const next = routeId && (direction === 0 || direction === 1) ? { routeId, direction } : null
    if (previous?.routeId === next?.routeId && previous?.direction === next?.direction) return

    this.busDirectionFilter = next
    const layerIds = [ ...new Set([ previous?.routeId, next?.routeId ].filter(Boolean)) ]
      .filter((layerId) => this.layerVisible[layerId] && this.layerGroups[layerId])
    if (layerIds.length > 0) await this.rebuildRouteLayers(layerIds)
  }

  busDirectionFilterFor(route) {
    const filter = this.busDirectionFilter
    return filter && route?.id === filter.routeId ? filter.direction : null
  }

  formatRouteStopRef(ref, route) {
    if (!ref) return ref

    if (route?.id === "taiwan_hsr" && /^\d{1,2}$/.test(ref)) {
      return ref.padStart(2, "0")
    }

    return ref
  }

  stationRefsForRouteStop(stationRef, route) {
    const parts = this.transferStationRefs(stationRef)
    if (parts.length <= 1) {
      return { primary: stationRef, secondary: null, orderedParts: parts }
    }

    const routeRef = route?.ref
    const routeId = route?.id
    const primary = parts.find((ref) => this.stationRefMatchesRoute(ref, routeRef, routeId)) || parts[0]
    const secondary = parts.find((ref) => ref !== primary) || null
    const orderedParts = secondary ? [ primary, secondary ] : [ primary ]

    return { primary, secondary, orderedParts }
  }

  buildRouteStopItem(route, station, sequence) {
    const item = document.createElement("li")
    const button = document.createElement("button")
    const isInSystemTransfer = this.isInSystemInStationTransferRef(station.ref, route?.id)
    const isCrossSystemTransfer = this.isCrossSystemTransferRef(station.ref)
    const refsForStop = this.stationRefsForRouteStop(station.ref, route)

    button.type = "button"
    button.className = "route-stop-item"
    if (isInSystemTransfer) button.classList.add("route-stop-item--transfer")
    if (isCrossSystemTransfer) button.classList.add("route-stop-item--cross-system-transfer")
    button.dataset.action = "click->map#focusRouteStop"
    button.dataset.mapRouteIdParam = route?.id || this.selectedRouteId
    button.dataset.mapRefParam = station.ref

    const indexEl = document.createElement("span")
    indexEl.className = "route-stop-item__index"
    indexEl.textContent = this.formatRouteStopRef(refsForStop.primary, route) || String(sequence)
    if (isInSystemTransfer || isCrossSystemTransfer) indexEl.title = station.ref

    const swatchEl = document.createElement("span")
    swatchEl.className = "route-stop-item__swatch"
    swatchEl.setAttribute("aria-hidden", "true")
    if (isInSystemTransfer) {
      swatchEl.append(this.buildRouteStopTransferMarker(route, station.ref))
    } else if (isCrossSystemTransfer) {
      swatchEl.append(this.buildRouteStopCrossSystemTransferMarker())
    }

    const nameEl = document.createElement("span")
    nameEl.className = "route-stop-item__name"
    nameEl.textContent = this.stationDisplayName(station)
    if (station.platform) nameEl.append(this.buildPlatformBadge(station.platform))
    if (station.note) nameEl.append(this.buildStopNoteBadge(station.note))
    const boardingRole = this.intercityBoardingRole(route, station)
    if (boardingRole) nameEl.append(this.buildBoardingRoleBadge(boardingRole))
    if (station.timed_skip) nameEl.append(this.buildTimedSkipBadge(station.timed_skip))

    const refEl = document.createElement("span")
    refEl.className = "route-stop-item__ref"
    refEl.textContent = isInSystemTransfer ? (this.formatRouteStopRef(refsForStop.secondary, route) || "") : ""
    if (isInSystemTransfer || isCrossSystemTransfer) refEl.title = station.ref

    if (route?.city_id) {
      const etaEl = document.createElement("span")
      etaEl.className = "route-stop-item__eta"
      etaEl.dataset.tone = "loading"
      item.dataset.stopRef = station.ref || ""
      item.dataset.stopName = station.name || ""
      item.dataset.stopDirection = station.direction ?? ""
      button.classList.add("route-stop-item--no-index")
      button.append(swatchEl, nameEl, refEl, etaEl)
    } else {
      button.append(indexEl, swatchEl, nameEl, refEl)
    }
    item.append(button)
    return item
  }

  intercityBoardingRole(route, station) {
    if (route?.city_id !== "InterCity") return null
    if (station?.boarding_role === "board" || station?.boarding_role === "alight") return station.boarding_role
    return null
  }

  buildBoardingRoleBadge(role) {
    const badge = document.createElement("span")
    badge.className = "bus-platform-badge bus-boarding-role-badge"
    badge.textContent = role === "alight" ? this.t("bus.alight_stop") : this.t("bus.board_stop")
    return badge
  }

  buildTimedSkipBadge(timedSkip) {
    const badge = document.createElement("span")
    badge.className = "bus-platform-badge bus-platform-badge--timed-skip"
    badge.textContent = this.t("bus.timed_skip_stop")
    const detail = this.timedSkipDetailText(timedSkip)
    if (detail) badge.title = detail
    return badge
  }

  timedSkipDetailText(timedSkip) {
    if (!timedSkip) return ""
    const windows = Array.isArray(timedSkip.windows)
      ? timedSkip.windows.map((pair) => Array.isArray(pair) ? pair.join("–") : String(pair)).filter(Boolean)
      : []
    if (timedSkip.days === "holiday" && !windows.length) return this.t("bus.timed_skip_holiday")
    if (!windows.length) return this.t("bus.timed_skip_stop")
    const daysKey = timedSkip.days === "daily"
      ? "bus.timed_skip_days_daily"
      : timedSkip.days === "holiday"
        ? "bus.timed_skip_days_holiday"
        : "bus.timed_skip_days_weekday"
    return this.t("bus.timed_skip_windows", { days: this.t(daysKey), windows: windows.join("、") })
  }

  buildPlatformBadge(platform) {
    const badge = document.createElement("span")
    badge.className = "bus-platform-badge"
    badge.textContent = platform
    return badge
  }

  buildStopNoteBadge(note) {
    const badge = document.createElement("span")
    badge.className = "bus-platform-badge route-stop-item__note"
    badge.textContent = note
    return badge
  }

  platformBadgeHtml(platform) {
    return platform ? ` <span class="bus-platform-badge">${this.escapeHtml(platform)}</span>` : ""
  }

  buildRouteStopTransferMarker(route, stationRef) {
    const marker = document.createElement("span")
    marker.className = "route-stop-item__transfer-marker transfer-station-marker"

    const { orderedParts } = this.stationRefsForRouteStop(stationRef, route)

    orderedParts.slice(0, 2).forEach((part) => {
      const half = document.createElement("span")
      half.className = "transfer-station-marker__half"
      half.style.backgroundColor = this.colorForStationRef(part) || "#666666"
      marker.append(half)
    })

    return marker
  }

  buildRouteStopCrossSystemTransferMarker() {
    const marker = document.createElement("span")
    marker.className = "route-stop-item__transfer-line"
    return marker
  }

  setRouteBrowserStopsOpen(open) {
    if (this.hasRouteBrowserTarget) {
      this.routeBrowserTarget.classList.toggle("route-browser--stops-open", open)
    }

    if (this.hasRouteStopsPanelTarget) {
      this.routeStopsPanelTarget.classList.toggle("hidden", !open)
      this.routeStopsPanelTarget.classList.toggle("flex", open)
    }

    if (!open) {
      this.routeStopsTabRouteId = null
      if (this.busDirectionFilter) void this.setBusDirectionFilter(null, null)
    }
  }

  async handleCollapsibleOpened(event) {
    const fold = event.target
    if (!(fold instanceof HTMLElement)) return
    // City/region folds nest many band buckets — only hydrate the fold that
    // actually owns route rows (band / operator), or search freezes the tab.
    if (!fold.classList.contains("bus-fold--band") && !fold.classList.contains("bus-fold--operator")) {
      return
    }

    await this.ensureBusManifest()
    fold.querySelectorAll('[data-map-target~="busRouteBucket"]').forEach((bucket) => {
      this.hydrateBusRouteBucket(bucket)
    })
  }

  async hydrateBusBucketsMatching(tokens, filters = {}) {
    if (!this.hasBusRouteBucketTarget) return 0

    await this.ensureBusManifest()
    let hydrated = 0
    this.busRouteBucketTargets.forEach((bucket) => {
      if (bucket.dataset.hydrated === "true") return
      if (!this.busCityMatches(bucket.dataset.busCity, filters.city)) return

      const routeIds = this.routeIdsForBusBucket(bucket)
      const anyMatch = routeIds.some((routeId) => {
        const route = this.findRoute(routeId)
        if (!route || !this.busRouteMatchesFilters(route, filters)) return false
        const text = this.normalizeSearchQuery(this.busRouteSearchBlob(route))
        return tokens.every((token) => text.includes(token))
      })
      if (!anyMatch) return

      this.hydrateBusRouteBucket(bucket)
      if (bucket.dataset.hydrated === "true") hydrated += 1
    })
    return hydrated
  }

  busRouteSearchBlob(route) {
    const ntTrunk = this.busNewTaipeiTrunkRoute(route?.ref, route?.city_id)
    return [
      route.name,
      route.name_en,
      route.ref,
      route.id,
      route.operator,
      route.operator_en,
      route.operator_2,
      route.operator_2_en,
      route.city_id,
      route.via,
      route.departure,
      route.destination,
      route.departure_en,
      route.destination_en,
      route.city_id === "Taoyuan" ? this.taoyuanTrunkName(route.ref) : "",
      ntTrunk ? "一般公車 新北市幹線公車 New Taipei City trunk buses" : ""
    ].filter(Boolean).join(" ")
  }

  routeIdsForBusBucket(bucket) {
    if (!(bucket instanceof HTMLElement)) return []

    const city = bucket.dataset.busCity
    const band = bucket.dataset.busBand
    const operatorId = bucket.dataset.busOperator
    if (city || band || operatorId) {
      return this.routeIdsForBusScope({ city, band, operatorId })
    }

    return this.routeIdsFromParam(bucket.dataset.routeIds)
  }

  hydrateBusRouteBucket(bucket) {
    if (!(bucket instanceof HTMLElement)) return
    if (bucket.dataset.hydrated === "true") return

    const routeIds = this.routeIdsForBusBucket(bucket)
    if (routeIds.length === 0) {
      bucket.dataset.hydrated = "true"
      bucket.replaceChildren()
      const empty = document.createElement("p")
      empty.className = "bus-fold__empty px-1 py-1.5 text-xs text-muted-foreground"
      empty.textContent = this.t("bus.empty")
      bucket.append(empty)
      return
    }

    // Manifest may still be empty if a fold opens during a failed boot — keep
    // the placeholder so a later open / search can retry.
    if (!this.routesManifest?.bus?.length) return

    const fragment = document.createDocumentFragment()
    routeIds
      .map((routeId) => this.findRoute(routeId))
      .filter(Boolean)
      .sort((left, right) => this.compareBusRoutes(left, right))
      .forEach((route) => fragment.append(this.buildBusRouteSearchRow(route)))

    if (fragment.childNodes.length === 0) return

    bucket.replaceChildren(fragment)
    bucket.dataset.hydrated = "true"

    // Newly inserted checkboxes start enabled once boot has finished.
    if (!this.booting && this.mapReady) {
      bucket.querySelectorAll('input[data-map-target~="layerCheckbox"]').forEach((checkbox) => {
        checkbox.disabled = false
      })
    }

    this.syncRouteGroupCheckboxes()
  }

  // SHA1("繞駛三總")[0,10] — campus path ids from timed detours / 經三總 splits.
  static CAMPUS_DETOUR_SLUG = "1652fe7623"

  // 0 = 繞駛三總 (draw / list first), 2 = timed / 不經三總 sibling.
  busCampusSpanRank(route) {
    const span = route?.campus_span
    if (span === "inside") return 0
    if (span === "outside") return 2
    const via = String(route?.via || "")
    const id = String(route?.id || "")
    const slug = this.constructor.CAMPUS_DETOUR_SLUG
    if (via.includes("不繞駛三總")) return 2
    if (via.includes("繞駛三總") || id.endsWith(`_${slug}`) || id.includes(`_${slug}_`)) return 0
    return 1
  }

  compareBusRoutes(left, right) {
    const leftRef = String(left.ref || "")
    const rightRef = String(right.ref || "")
    const leftNumber = leftRef.match(/\d+/)
    const rightNumber = rightRef.match(/\d+/)

    if (leftNumber && rightNumber) {
      const diff = Number.parseInt(leftNumber[0], 10) - Number.parseInt(rightNumber[0], 10)
      if (diff !== 0) return diff
    } else if (leftNumber || rightNumber) {
      return leftNumber ? -1 : 1
    }

    return leftRef.localeCompare(rightRef, "zh-Hant", { numeric: true }) ||
      this.busCampusSpanRank(left) - this.busCampusSpanRank(right) ||
      String(left.id).localeCompare(String(right.id), "zh-Hant", { numeric: true })
  }

  // When both campus paths are on the map, keep 繞駛三總 above 不繞駛.
  restackBusCampusLayers() {
    if (!this.map || !this.layerGroups) return

    const stack = []
    this.visibleRouteLayerIds().forEach((layerId) => {
      const route = this.findRoute(layerId)
      const group = this.layerGroups[layerId]
      if (!route?.city_id || !group || !this.map.hasLayer(group)) return
      stack.push({ group, rank: this.busCampusSpanRank(route) })
    })
    if (stack.length < 2) return

    // bringToFront last wins — outside first, inside last.
    stack.sort((left, right) => right.rank - left.rank)
    stack.forEach(({ group }) => {
      group.bringToFront()
      // FeatureGroup.bringToFront walks stamp order; pale outlines are newer
      // stamps and would cover the washed stroke without this restack.
      this.restackPaleStrokeOutlines(group)
    })
  }

  buildBusRouteSearchRow(route) {
    const displayName = this.routeDisplayName(route) || route.ref || route.id
    const color = this.routeDisplayColor(route) || route.color || "#2563eb"
    const searchText = this.busRouteSearchBlob(route)

    const item = document.createElement("div")
    item.className = "route-search-item group flex w-full items-start gap-2 rounded-lg border border-transparent px-2 py-2 transition-colors hover:border-border/60 hover:bg-accent/50"
    item.dataset.mapTarget = "layerSearchItem"
    item.dataset.category = "bus"
    item.dataset.routeId = route.id
    item.dataset.searchText = searchText
    if (route.city_id) item.dataset.busCity = route.city_id
    if (route.operator_id) item.dataset.busOperator = route.operator_id

    const checkbox = document.createElement("input")
    checkbox.type = "checkbox"
    checkbox.id = `layer-${route.id}`
    checkbox.className = `${this.layerCheckboxClassName()} mt-0.5 shrink-0`
    checkbox.disabled = true
    checkbox.setAttribute("aria-label", this.t("show_on_map", { name: displayName }))
    checkbox.dataset.mapTarget = "layerCheckbox"
    checkbox.dataset.action = "click->map#stopCheckboxEvent change->map#toggleLayer"
    checkbox.dataset.mapLayerParam = route.id
    if (this.layerVisible[route.id]) checkbox.checked = true

    const open = document.createElement("button")
    open.type = "button"
    open.className = "route-search-item__link flex min-w-0 flex-1 items-start gap-2 text-left text-foreground"
    open.dataset.action = "click->map#selectRoute"
    open.dataset.mapRouteIdParam = route.id
    open.setAttribute("aria-label", this.t("route_details", { name: displayName }))

    const swatch = document.createElement("span")
    swatch.className = "mt-1.5 size-2.5 shrink-0 rounded-full"
    this.paintFrequencySwatch(swatch, color, route)

    const textWrap = document.createElement("span")
    textWrap.className = "min-w-0 flex-1"

    const titleRow = document.createElement("span")
    titleRow.className = "flex min-w-0 items-center gap-1.5 overflow-hidden"

    const termini = this.busTerminiLabel(route)
    if (termini) {
      open.setAttribute("aria-label", this.t("route_details", { name: `${displayName} ${termini}` }))
    }
    const refLabel = this.routeRefBadge(route)
    const noteLabels = [
      this.busOneWayLabel(route),
      this.busOffDaysLabel(route.off_days),
      this.busServiceNoteLabel(route)
    ].filter(Boolean)

    // Bus rows: number + termini + notes share one marquee so nothing truncates mid-name.
    if (route.city_id) {
      const items = [
        { text: displayName, className: "text-sm font-medium leading-tight" }
      ]
      if (termini) items.push({ text: termini, className: "route-termini", title: termini })
      if (refLabel) {
        items.push({
          text: refLabel,
          className: "rounded bg-muted px-1.5 py-0.5 text-[10px] font-medium text-muted-foreground"
        })
      }
      noteLabels.forEach((label) => items.push({ text: label, className: "route-off-days-badge" }))
      const marquee = this.buildRouteNotesMarquee(items)
      marquee.classList.add("flex-1")
      titleRow.append(marquee)
    } else {
      const nameEl = document.createElement("span")
      nameEl.className = "shrink-0 text-sm font-medium leading-tight"
      nameEl.textContent = displayName
      titleRow.append(nameEl)
      if (refLabel) {
        const refEl = document.createElement("span")
        refEl.className = "shrink-0 rounded bg-muted px-1.5 py-0.5 text-[10px] font-medium text-muted-foreground"
        refEl.textContent = refLabel
        titleRow.append(refEl)
      }
      if (noteLabels.length) {
        titleRow.append(this.buildRouteNotesMarquee(
          noteLabels.map((label) => ({ text: label, className: "route-off-days-badge" }))
        ))
      }
    }
    textWrap.append(titleRow)

    if (route.via && !this.routeViaRepeatsName(route)) {
      const via = document.createElement("span")
      via.className = "mt-0.5 line-clamp-2 text-xs leading-snug text-muted-foreground"
      via.textContent = this.routeViaText(route)
      textWrap.append(via)
    }

    open.append(swatch, textWrap)
    item.append(checkbox, open)
    return item
  }

  busOneWayLabel(route) {
    if (!route || route.loop) return null
    return route.one_way ? this.t("bus.one_way") : null
  }

  busOneWayBadgeHtml(route) {
    const label = this.busOneWayLabel(route)
    return label ? `<span class="route-off-days-badge">${this.escapeHtml(label)}</span>` : ""
  }

  busOffDaysLabel(offDays) {
    if (!Array.isArray(offDays) || offDays.length === 0) return null
    const key = `bus.off_days.${[ ...new Set(offDays) ].sort().join("_")}`
    const label = this.t(key)
    return label === key ? null : label
  }

  busOffDaysBadgeHtml(offDays) {
    const label = this.busOffDaysLabel(offDays)
    return label ? `<span class="route-off-days-badge">${this.escapeHtml(label)}</span>` : ""
  }

  busServiceNoteLabel(route) {
    if (!route) return null
    const note = this.isEnglishLocale() ? route.service_note_en : route.service_note
    return note ? String(note) : null
  }

  busServiceNoteBadgeHtml(route) {
    const label = this.busServiceNoteLabel(route)
    return label ? `<span class="route-off-days-badge">${this.escapeHtml(label)}</span>` : ""
  }

  busDetourHoursLabel(route) {
    const [ from, to ] = String(route?.detour_hours || "").split("-")
    if (!from || !to) return null
    if (route?.campus_span === "inside") return null
    const via = String(route?.via || "")
    if (via.includes("前、") && via.includes("後不繞")) return null
    const label = via.split("、").pop()
    const key = label.startsWith("不") ? "bus.detour_hours.plain" : "bus.detour_hours.detour"
    return this.t(key, { from, to })
  }

  busDetourHoursBadgeHtml(route) {
    const label = this.busDetourHoursLabel(route)
    return label ? `<span class="route-off-days-badge">${this.escapeHtml(label)}</span>` : ""
  }

  buildRouteNotesMarquee(items) {
    const entries = this.normalizeMarqueeItems(items)
    if (!entries.length) return document.createDocumentFragment()

    const host = document.createElement("span")
    host.className = "route-notes-marquee min-w-0"
    host.dataset.controller = "route-notes-marquee"
    const track = document.createElement("span")
    track.className = "route-notes-marquee__track"
    track.dataset.routeNotesMarqueeTarget = "track"
    const group = document.createElement("span")
    group.className = "route-notes-marquee__group"
    group.dataset.routeNotesMarqueeTarget = "group"
    entries.forEach((entry) => {
      const badge = document.createElement("span")
      badge.className = `${entry.className} shrink-0`.trim()
      badge.textContent = entry.text
      if (entry.title) badge.title = entry.title
      group.append(badge)
    })
    track.append(group)
    host.append(track)
    return host
  }

  normalizeMarqueeItems(items) {
    return (Array.isArray(items) ? items : []).filter(Boolean).map((item) => {
      if (typeof item === "string") {
        return { text: item, className: "route-off-days-badge" }
      }
      return {
        text: String(item.text || ""),
        className: item.className || "route-off-days-badge",
        title: item.title || ""
      }
    }).filter((item) => item.text)
  }

  routeNotesMarqueeHtml(items) {
    const entries = this.normalizeMarqueeItems(items)
    if (!entries.length) return ""
    const badges = entries.map((entry) => {
      const title = entry.title ? ` title="${this.escapeHtml(entry.title)}"` : ""
      return `<span class="${this.escapeHtml(entry.className)} shrink-0"${title}>${this.escapeHtml(entry.text)}</span>`
    }).join("")
    return `<span class="route-notes-marquee" data-controller="route-notes-marquee"><span class="route-notes-marquee__track" data-route-notes-marquee-target="track"><span class="route-notes-marquee__group" data-route-notes-marquee-target="group">${badges}</span></span></span>`
  }

  layerCheckboxClassName() {
    return [
      "peer h-4 w-4 shrink-0 rounded-sm border border-input ring-offset-background accent-primary",
      "disabled:cursor-not-allowed disabled:opacity-50",
      "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2",
      "relative z-10"
    ].join(" ")
  }

  focusRouteStop(event) {
    const routeId = event.params.routeId
    const ref = event.params.ref
    const latlng = this.stationCoordsByRouteRef[routeId]?.[ref]
    const name = this.stationNameForRef(ref, routeId) || ref

    if (latlng && this.map) {
      this.map.setView(latlng, Math.max(this.map.getZoom(), 14))
    }

    if (this.routeIsFlight(routeId)) return

    this.openStationBoard({ routeId, ref, name })
  }

  syncRouteInspectorModeLabels(route) {
    const flightRoute = this.routeIsFlight(route?.id)
    if (!this.hasRouteViewTabTarget) return

    this.routeViewTabTargets.forEach((tab) => {
      const view = tab.dataset.view
      tab.dataset.defaultLabel ||= tab.textContent
      tab.textContent = (view === "details" && flightRoute)
        ? this.t("water_air_detail.flights")
        : tab.dataset.defaultLabel
      // Flights have no stops / route-map tabs — hide the whole switcher.
      const allowed = flightRoute ? false : true
      tab.hidden = !allowed
      tab.classList.toggle("hidden", !allowed)
    })

    const switcher = this.routeViewTabTargets[0]?.closest(".route-view-switcher")
    if (switcher) switcher.classList.toggle("hidden", flightRoute)
  }

  fastBasemapUrl() {
    return this.cartoBasemapUrl()
  }

  cartoBasemapUrl() {
    const dark = document.documentElement.classList.contains("dark")
    const url = dark ? CARTO_DARK_BASEMAP_URL : CARTO_LIGHT_BASEMAP_URL
    const key = this.hasCartoApiKeyValue ? this.cartoApiKeyValue.trim() : ""
    return key ? `${url}?key=${encodeURIComponent(key)}` : url
  }

  googleMapsAvailable() {
    return this.hasGoogleMapsApiKeyValue && this.googleMapsApiKeyValue.trim() !== ""
  }

  readBasemapStyle() {
    const available = this.googleMapsAvailable()
    try {
      const stored = window.localStorage?.getItem(BASEMAP_MODE_STORAGE_KEY)
      if (stored === "google") return available ? "google" : "nlsc"
      if (stored === "sat" || stored === "carto") return stored
      if (stored === "nlsc") {
        if (available && window.localStorage.getItem(GOOGLE_DEFAULTED_STORAGE_KEY) !== "1") {
          window.localStorage.setItem(GOOGLE_DEFAULTED_STORAGE_KEY, "1")
          window.localStorage.setItem(BASEMAP_MODE_STORAGE_KEY, "google")
          return "google"
        }
        return "nlsc"
      }

      const legacyMode = window.localStorage?.getItem(LEGACY_BASEMAP_MODE_STORAGE_KEY)
      if (legacyMode === "sat") return "sat"

      const legacyNlsc = window.localStorage?.getItem(LEGACY_NLSC_ENABLED_STORAGE_KEY)
      if (legacyNlsc === "0") return "carto"

      return available ? "google" : "nlsc"
    } catch (_error) {
      return available ? "google" : "nlsc"
    }
  }

  usesNlscPrimary() {
    return this.basemapStyle === "nlsc"
  }

  primaryBasemapUrl() {
    if (this.basemapStyle === "sat") return ESRI_SAT_BASEMAP_URL
    if (this.basemapStyle === "carto") return this.cartoBasemapUrl()
    return NLSC_BASEMAP_URL
  }

  primaryBasemapOptions() {
    if (this.basemapStyle === "sat") {
      return {
        maxZoom: 19,
        attribution: ESRI_SAT_BASEMAP_ATTRIBUTION
      }
    }

    if (this.basemapStyle === "carto") {
      return {
        subdomains: "abcd",
        maxZoom: 20,
        attribution: CARTO_BASEMAP_ATTRIBUTION
      }
    }

    return {
      maxZoom: 19,
      maxNativeZoom: 19,
      attribution: `&copy; <a href="https://maps.nlsc.gov.tw/" target="_blank" rel="noopener">${NLSC_BASEMAP_ATTRIBUTION_NAMES[this.isEnglishLocale() ? "en" : "zh"]}</a>`
    }
  }

  syncPrimaryBasemap() {
    if (!this.tileLayer) return

    const options = this.primaryBasemapOptions()
    this.tileLayer.setUrl(this.primaryBasemapUrl())
    if (options.attribution) this.tileLayer.options.attribution = options.attribution
    if (options.maxZoom) this.tileLayer.options.maxZoom = options.maxZoom
    if (options.maxNativeZoom) {
      this.tileLayer.options.maxNativeZoom = options.maxNativeZoom
    } else {
      delete this.tileLayer.options.maxNativeZoom
    }
    if (options.subdomains) {
      this.tileLayer.options.subdomains = options.subdomains
    } else {
      delete this.tileLayer.options.subdomains
    }
    this.syncPrimaryBasemapClass()
  }

  syncPrimaryBasemapClass() {
    const container = this.tileLayer?.getContainer?.()
    if (!container) return

    const dark = document.documentElement.classList.contains("dark")
    container.classList.toggle("nlsc-basemap-tiles", this.usesNlscPrimary())
    container.classList.toggle("nlsc-basemap-tiles--dark", this.usesNlscPrimary() && dark)
  }

  syncBasemapSelect() {
    if (!this.hasBasemapSelectTarget) return

    this.basemapSelectTarget.value = this.basemapStyle
  }

  googleStylesKey() {
    return document.documentElement.classList.contains("dark") ? "dark" : "light"
  }

  googleBasemapStyles() {
    const styles = [
      { featureType: "transit", stylers: [ { visibility: "off" } ] },
      { featureType: "poi", stylers: [ { visibility: "off" } ] }
    ]
    if (this.googleStylesKey() !== "dark") return styles

    return styles.concat([
      { elementType: "geometry", stylers: [ { color: "#1d2c4d" } ] },
      { elementType: "labels.text.fill", stylers: [ { color: "#8ec3b9" } ] },
      { elementType: "labels.text.stroke", stylers: [ { color: "#1a3646" } ] },
      { featureType: "road", elementType: "geometry", stylers: [ { color: "#304a7d" } ] },
      { featureType: "road", elementType: "labels.text.fill", stylers: [ { color: "#98a5be" } ] },
      { featureType: "water", elementType: "geometry", stylers: [ { color: "#0e1626" } ] }
    ])
  }

  preferGoogleRasterMap() {
    const maps = window.google?.maps
    if (!maps?.Map || maps.Map.__rasterWrapped) return

    const OriginalMap = maps.Map
    function RasterMap(element, options = {}) {
      const renderingType = maps.RenderingType?.RASTER || "RASTER"
      return new OriginalMap(element, { renderingType, ...options })
    }
    RasterMap.prototype = OriginalMap.prototype
    RasterMap.__rasterWrapped = true
    maps.Map = RasterMap
  }

  loadGoogleMaps() {
    if (window.google?.maps?.Map) {
      this.preferGoogleRasterMap()
      return Promise.resolve()
    }

    const key = this.googleMapsApiKeyValue.trim()
    this.bindGoogleAuthFailure()
    window.__googleMapsLoad ||= new Promise((resolve, reject) => {
      const callback = `__googleMapsReady_${Date.now()}`
      const lang = (document.documentElement.lang || "zh-TW").toLowerCase().startsWith("en") ? "en" : "zh-TW"
      window[callback] = () => {
        delete window[callback]
        resolve()
      }
      const script = document.createElement("script")
      script.src = `https://maps.googleapis.com/maps/api/js?key=${encodeURIComponent(key)}&v=weekly&language=${lang}&region=TW&callback=${encodeURIComponent(callback)}`
      script.async = true
      script.onerror = () => {
        window.__googleMapsLoad = null
        reject(new Error("Google Maps failed to load"))
      }
      document.head.appendChild(script)
    })

    return window.__googleMapsLoad.then(() => this.preferGoogleRasterMap())
  }

  bindGoogleAuthFailure() {
    if (window.__googleMapsAuthBound) return
    window.__googleMapsAuthBound = true
    const previous = window.gm_authFailure
    window.gm_authFailure = () => {
      if (typeof previous === "function") previous()
      window.__googleMapsAuthFailed = true
      document.dispatchEvent(new CustomEvent("google-maps:auth-failure"))
    }
  }

  fallbackFromGoogleBasemap() {
    if (this.basemapStyle !== "google" || !this.map) return
    this.basemapRequest = (this.basemapRequest || 0) + 1
    this.basemapStyle = "nlsc"
    try {
      window.localStorage?.setItem(BASEMAP_MODE_STORAGE_KEY, "nlsc")
    } catch (_error) {
      // ignore storage failures
    }
    if (this.googleLayer && this.map.hasLayer(this.googleLayer)) this.map.removeLayer(this.googleLayer)
    this.syncPrimaryBasemap()
    this.ensureRasterBasemap()
    this.syncBasemapSelect()
    this.map.getContainer()?.classList.toggle("map-basemap--satellite", false)
  }

  loadGoogleMutant() {
    if (window.L?.gridLayer?.googleMutant) return Promise.resolve()

    window.__googleMutantLoad ||= new Promise((resolve, reject) => {
      const script = document.createElement("script")
      script.src = GOOGLE_MUTANT_URL
      script.async = true
      script.onload = () => resolve()
      script.onerror = () => {
        window.__googleMutantLoad = null
        reject(new Error("Google Mutant failed to load"))
      }
      document.head.appendChild(script)
    })

    return window.__googleMutantLoad
  }

  ensureRasterBasemap() {
    if (!this.map || !this.tileLayer) return
    if (!this.map.hasLayer(this.tileLayer)) this.tileLayer.addTo(this.map)
    this.tileLayer.bringToBack()
  }

  async applyBasemap() {
    const request = (this.basemapRequest = (this.basemapRequest || 0) + 1)

    if (this.basemapStyle !== "google") {
      if (this.googleLayer && this.map?.hasLayer(this.googleLayer)) this.map.removeLayer(this.googleLayer)
      this.syncPrimaryBasemap()
      this.ensureRasterBasemap()
      return
    }

    try {
      await this.loadGoogleMaps()
      await this.loadGoogleMutant()
      if (request !== this.basemapRequest || !this.map || this.basemapStyle !== "google") return
      if (window.__googleMapsAuthFailed) throw new Error("Google Maps rejected the key")

      const stylesKey = this.googleStylesKey()
      if (!this.googleLayer || this.googleLayerStylesKey !== stylesKey) {
        if (this.googleLayer && this.map.hasLayer(this.googleLayer)) this.map.removeLayer(this.googleLayer)
        this.googleLayer = window.L.gridLayer.googleMutant({
          type: "roadmap",
          maxZoom: 19,
          styles: this.googleBasemapStyles()
        })
        this.googleLayerStylesKey = stylesKey
      }
      if (this.tileLayer && this.map.hasLayer(this.tileLayer)) this.map.removeLayer(this.tileLayer)
      if (!this.map.hasLayer(this.googleLayer)) this.googleLayer.addTo(this.map)
      this.googleLayer.bringToBack()
    } catch (_error) {
      if (request !== this.basemapRequest || !this.map) return
      this.fallbackFromGoogleBasemap()
    }
  }

  setBasemapStyle(event) {
    const style = event?.target?.value
    if (!style || style === this.basemapStyle) return
    if (style !== "nlsc" && style !== "carto" && style !== "sat" && style !== "google") return
    if (style === "google" && !this.googleMapsAvailable()) return

    this.basemapStyle = style

    try {
      window.localStorage?.setItem(BASEMAP_MODE_STORAGE_KEY, this.basemapStyle)
      if (style !== "google") window.localStorage?.setItem(GOOGLE_DEFAULTED_STORAGE_KEY, "1")
    } catch (_error) {
      // ignore storage failures
    }

    this.applyBasemap()
    this.syncBasemapSelect()
    this.applyRouteEmphasis()
    this.refreshFrequencySwatches()
    this.scheduleBusArrowRefresh()
    this.map?.getContainer()?.classList.toggle("map-basemap--satellite", this.basemapStyle === "sat")
  }

  applyThemeBasemap() {
    if (this.basemapStyle === "carto") this.syncPrimaryBasemap()
    if (this.basemapStyle === "google") this.applyBasemap()
    this.syncPrimaryBasemapClass()
    this.applyRouteEmphasis()
    this.refreshFrequencySwatches()
    this.scheduleBusArrowRefresh()
  }

  watchThemeChanges() {
    this.applyThemeBasemap()
    this.map?.getContainer()?.classList.toggle("map-basemap--satellite", this.basemapStyle === "sat")

    this.themeObserver = new MutationObserver(() => this.applyThemeBasemap())
    this.themeObserver.observe(document.documentElement, {
      attributes: true,
      attributeFilter: [ "class" ]
    })
  }

  async setAllMetroLayersVisible(visible, { fitBounds = false } = {}) {
    const allMetroCheckbox = this.checkboxForLayer("all_metro")
    if (allMetroCheckbox) allMetroCheckbox.checked = visible

    await this.setRouteLayersVisible(this.allMetroRouteIds(), visible, {
      fitBounds,
      afterSync: () => {
        METRO_SYSTEM_IDS.forEach((systemId) => this.syncMetroSystemCheckbox(systemId))
        this.syncAllMetroCheckbox()
        this.syncAllTransitCheckbox()
      }
    })
  }

  async setAllTraLayersVisible(visible, { fitBounds = false } = {}) {
    this.traToggleCheckboxes().forEach((checkbox) => {
      checkbox.checked = visible
    })

    await this.setRouteLayersVisible(this.allTraRouteIds(), visible, {
      fitBounds,
      afterSync: () => {
        this.syncManifestSystemCheckbox("tra")
        this.syncAllTraCheckbox()
        this.syncAllTransitCheckbox()
      }
    })
  }

  async setAllTransitLayersVisible(visible, { fitBounds = false } = {}) {
    if (visible) {
      const allMetroCheckbox = this.checkboxForLayer("all_metro")
      if (allMetroCheckbox) allMetroCheckbox.checked = true
    }

    await this.setRouteLayersVisible(this.allTransitRouteIds(), visible, {
      fitBounds,
      afterSync: () => this.syncAllTransitCheckboxes()
    })
  }

  async setRouteLayersVisible(routeIds, visible, { fitBounds = false, afterSync = null, quietBoot = false } = {}) {
    if (routeIds.length === 0) {
      if (!visible) this.map?.fitBounds(LEAFLET_BOUNDS)
      return
    }

    this.setLayerControlsDisabled(true)
    const bulk = routeIds.length >= BUS_BULK_DEFER_THRESHOLD
    const busHeavy = bulk && routeIds.some((routeId) => this.findRoute(routeId)?.city_id)
    const concurrency = busHeavy ? BUS_BULK_LOAD_CONCURRENCY : LAYER_LOAD_CONCURRENCY

    try {
      if (visible) {
        this.bulkLayerLoadActive = busHeavy
        this.suppressShareUrl = busHeavy
        try {
          if (busHeavy) {
            routeIds.forEach((routeId) => {
              this.layerVisible[routeId] = true
              const checkbox = this.checkboxForLayer(routeId)
              if (checkbox) checkbox.checked = true
            })
            const immediate = routeIds.slice(0, BUS_BULK_IMMEDIATE_LOAD)
            const deferred = routeIds.slice(BUS_BULK_IMMEDIATE_LOAD)
            await this.mapPool(immediate, concurrency, async (routeId) => {
              await this.showLayer(routeId, {
                fitBounds: false,
                manageControl: false,
                deferSideEffects: true
              })
            }, { yieldEvery: 8, yieldMs: 0 })
            this.enqueueBusLayerLoads(deferred)
          } else {
            await this.mapPool(routeIds, concurrency, async (routeId) => {
              const trackBoot = this.booting && !quietBoot
              if (trackBoot) {
                const route = this.findRoute(routeId)
                this.startBootTask(`route:${routeId}`, this.routeDisplayName(route) || routeId)
              }
              try {
                await this.showLayer(routeId, {
                  fitBounds: false,
                  manageControl: false,
                  deferSideEffects: false
                })
                if (trackBoot) this.finishBootTask(`route:${routeId}`)
              } catch (error) {
                if (trackBoot) this.finishBootTask(`route:${routeId}`, "error")
                throw error
              }
            })
          }
        } finally {
          this.bulkLayerLoadActive = false
        }

        afterSync?.()

        if (busHeavy) {
          this.applyRouteEmphasis()
          this.refreshStationLabels()
          this.scheduleBusArrowRefresh()
        }

        if (fitBounds && routeIds.length <= BUS_BULK_FIT_BOUNDS_MAX) {
          this.fitVisibleRouteBounds()
        }
      } else {
        this.bulkLayerLoadActive = busHeavy
        this.suppressShareUrl = busHeavy
        this.cancelBusLayerLoadQueue(routeIds)
        try {
          routeIds.forEach((routeId) => {
            this.hideLayerWithCheckbox(routeId, this.checkboxForLayer(routeId), { deferSideEffects: busHeavy })
          })
        } finally {
          this.bulkLayerLoadActive = false
        }

        afterSync?.()

        if (busHeavy) {
          this.applyRouteEmphasis()
          this.refreshStationLabels()
          this.scheduleBusArrowRefresh()
        }
      }

      if (!busHeavy) {
        this.updateOutOfStationTransfers()
        this.updateMetroDepots()
        this.updateBusDepots()
        if (this.simulationAt && !this.booting) {
          this.ensureScheduleSnapshots(this.visibleRouteLayerIds())
          this.scheduleVehicleRefresh()
        }
      }
    } finally {
      this.suppressShareUrl = false
      this.setLayerControlsDisabled(false)
      if (!this.booting) this.scheduleShareUrlUpdate()
    }
  }

  enqueueBusLayerLoads(routeIds) {
    if (!this.busLoadQueue) this.busLoadQueue = []
    const pending = new Set(this.busLoadQueue)
    routeIds.forEach((routeId) => {
      if (!routeId || pending.has(routeId)) return
      pending.add(routeId)
      this.busLoadQueue.push(routeId)
    })
    this.prefetchBusRouteGeoJSON(this.busLoadQueue.slice(0, BUS_PREFETCH_AHEAD))
    this.pumpBusLoadQueue()
  }

  // Keep this bounded: thousands of parallel fetches make the browser fail
  // some of them (ERR_INSUFFICIENT_RESOURCES) and those routes drop out.
  prefetchBusRouteGeoJSON(routeIds) {
    ;(routeIds || []).forEach((routeId) => {
      const route = this.findRoute(routeId)
      const url = route?.file || route?.url
      if (!url || this.geoJSONCache[url]) return
      void this.fetchGeoJSON(url).catch(() => {})
    })
  }

  cancelBusLayerLoadQueue(routeIds = null) {
    if (!this.busLoadQueue?.length) return
    if (!routeIds) {
      this.busLoadQueue = []
      return
    }
    const drop = new Set(routeIds)
    this.busLoadQueue = this.busLoadQueue.filter((routeId) => !drop.has(routeId))
  }

  pumpBusLoadQueue() {
    if (this.busLoadPumping) return
    this.busLoadPumping = true

    const tick = async () => {
      try {
        const batch = []
        while (batch.length < BUS_IDLE_BATCH && this.busLoadQueue?.length) {
          const routeId = this.busLoadQueue.shift()
          if (!routeId) break
          if (!this.layerVisible[routeId]) continue
          const group = this.layerGroups[routeId]
          if (group && group.getLayers().length > 0) continue
          batch.push(routeId)
        }

        if (batch.length > 0) {
          // Keep the network warm for whatever is still waiting.
          this.prefetchBusRouteGeoJSON(this.busLoadQueue.slice(0, BUS_PREFETCH_AHEAD))
          await this.mapPool(batch, BUS_BULK_LOAD_CONCURRENCY, async (routeId) => {
            try {
              await this.showLayer(routeId, {
                fitBounds: false,
                manageControl: false,
                deferSideEffects: true
              })
            } catch (error) {
              console.warn("Deferred bus layer load failed", routeId, error)
            }
          }, { yieldEvery: 8, yieldMs: 0 })
          this.scheduleBusArrowRefresh()
        }
      } finally {
        if (this.busLoadQueue?.length) {
          // Not requestAnimationFrame: it never fires in a background tab.
          setTimeout(() => { void tick() }, BUS_IDLE_DELAY_MS)
        } else {
          this.busLoadPumping = false
          this.syncRouteGroupCheckboxes()
          this.syncAllTransitCheckboxes()
          this.applyRouteEmphasis()
          this.refreshStationLabels()
          this.scheduleBusArrowRefresh()
          this.scheduleShareUrlUpdate()
        }
      }
    }

    queueMicrotask(() => { void tick() })
  }

  async mapPool(items, concurrency, worker, { yieldEvery = 0, yieldMs = 0 } = {}) {
    const queue = items.slice()
    let completed = 0
    const runners = Array.from({ length: Math.min(concurrency, Math.max(queue.length, 1)) }, async () => {
      while (queue.length > 0) {
        const item = queue.shift()
        if (item === undefined) return
        await worker(item)
        completed += 1
        if (yieldEvery > 0 && completed % yieldEvery === 0) {
          await new Promise((resolve) => setTimeout(resolve, yieldMs))
        }
      }
    })

    await Promise.all(runners)
  }

  setLayerControlsDisabled(disabled) {
    if (!disabled && this.booting) return

    this.layerCheckboxTargets.forEach((checkbox) => {
      if (checkbox.dataset.available === "false") {
        checkbox.disabled = true
        return
      }

      checkbox.disabled = disabled
    })
  }

  checkboxForLayer(layerId) {
    return document.getElementById(`layer-${layerId}`)
  }

  routeIdsForSystem(systemId) {
    return (this.routesManifest[systemId] || [])
      .filter((route) => route.id)
      .map((route) => route.id)
  }

  allMetroRouteIds() {
    const ids = []

    METRO_SYSTEM_IDS.forEach((systemId) => {
      ids.push(...this.routeIdsForSystem(systemId))
    })

    return ids
  }

  allTraRouteIds() {
    return this.routeIdsForSystem("tra")
  }

  traToggleCheckboxes() {
    return [ "all_tra", "tra" ]
      .map((layerId) => this.checkboxForLayer(layerId))
      .filter(Boolean)
  }

  allTransitRouteIds() {
    return this.routeLayerIds().filter((routeId) => !this.findRoute(routeId)?.city_id)
  }

  transitSystemIds() {
    return [ "tra", "hsr", "sugar_railway", "other", "ferry", "flight" ]
  }

  isTraRoute(routeId) {
    return this.findRoute(routeId)?.system_id === "tra"
  }

  metroSystemForRoute(routeId) {
    const systemId = this.findRoute(routeId)?.system_id
    return METRO_SYSTEM_IDS.includes(systemId) ? systemId : null
  }

  manifestSystemForRoute(routeId) {
    const metroSystemId = this.metroSystemForRoute(routeId)
    if (metroSystemId) return metroSystemId

    const systemId = this.findRoute(routeId)?.system_id
    return this.transitSystemIds().includes(systemId) ? systemId : null
  }

  syncMetroSystemCheckbox(systemId) {
    const checkbox = this.checkboxForLayer(systemId)
    if (!checkbox) return

    const routeIds = this.routeIdsForSystem(systemId)
    if (routeIds.length === 0) return

    const allOn = routeIds.every((routeId) => this.layerVisible[routeId])
    const anyOn = routeIds.some((routeId) => this.layerVisible[routeId])

    checkbox.checked = allOn
    checkbox.indeterminate = anyOn && !allOn
  }

  syncAllMetroCheckbox() {
    const checkbox = this.checkboxForLayer("all_metro")
    if (!checkbox) return

    this.syncRouteGroupCheckbox(checkbox, this.allMetroRouteIds())
  }

  syncAllTransitCheckbox() {
    const checkbox = this.checkboxForLayer("all_transit")
    if (!checkbox) return

    this.syncRouteGroupCheckbox(checkbox, this.allTransitRouteIds())
  }

  syncAllTraCheckbox() {
    const routeIds = this.allTraRouteIds()
    if (routeIds.length === 0) return

    this.traToggleCheckboxes().forEach((checkbox) => {
      this.syncRouteGroupCheckbox(checkbox, routeIds)
    })
  }

  syncRouteGroupCheckbox(checkbox, routeIds) {
    if (routeIds.length === 0) return

    const allOn = routeIds.every((routeId) => this.layerVisible[routeId])
    const anyOn = routeIds.some((routeId) => this.layerVisible[routeId])

    checkbox.checked = allOn
    checkbox.indeterminate = anyOn && !allOn
  }

  syncAllTransitCheckboxes() {
    METRO_SYSTEM_IDS.forEach((systemId) => this.syncMetroSystemCheckbox(systemId))
    this.transitSystemIds().forEach((systemId) => this.syncManifestSystemCheckbox(systemId))
    this.syncAllMetroCheckbox()
    this.syncAllTraCheckbox()
    this.syncAllTransitCheckbox()
    this.syncRouteGroupCheckboxes()
  }

  syncManifestSystemCheckbox(systemId) {
    const checkbox = this.checkboxForLayer(systemId)
    if (!checkbox) return

    this.syncRouteGroupCheckbox(checkbox, this.routeIdsForSystem(systemId))
  }

  routeIdsFromParam(value) {
    if (Array.isArray(value)) return value.map((id) => String(id).trim()).filter(Boolean)

    return String(value || "")
      .split(",")
      .map((id) => id.trim())
      .filter(Boolean)
  }

  routeIdsForBusGroup(group) {
    const key = String(group || "").trim()
    if (!key) return []

    const buses = Array.isArray(this.routesManifest?.bus) ? this.routesManifest.bus : []
    if (key === "GreaterTaipei") {
      return buses
        .filter((route) => route?.city_id === "Taipei" || route?.city_id === "NewTaipei")
        .map((route) => route.id)
        .filter(Boolean)
    }

    return buses
      .filter((route) => route?.city_id === key)
      .map((route) => route.id)
      .filter(Boolean)
  }

  routeIdsForBusScope({ city = null, band = null, section = null, operatorId = null } = {}) {
    const cityKey = String(city || "").trim()
    const bandKey = band == null || band === "" ? null : String(band).trim()
    const sectionKey = section == null || section === "" ? null : String(section).trim()
    const operatorKey = operatorId == null || operatorId === "" ? null : String(operatorId).trim()
    if (!cityKey && !bandKey && !sectionKey && !operatorKey) return []

    const buses = Array.isArray(this.routesManifest?.bus) ? this.routesManifest.bus : []
    return buses
      .filter((route) => {
        if (!route?.id) return false
        if (cityKey === "GreaterTaipei") {
          if (route.city_id !== "Taipei" && route.city_id !== "NewTaipei") return false
        } else if (cityKey && route.city_id !== cityKey) {
          return false
        }
        if (operatorKey && String(route.operator_id || "") !== operatorKey && String(route.operator_id_2 || "") !== operatorKey) return false
        if (bandKey != null) {
          const routeBands = this.busBrowseBandKeys(route.ref, route.city_id)
          if (!routeBands.includes(bandKey)) return false
        }
        if (sectionKey != null) {
          const routeBands = this.busBrowseBands(route.ref, route.city_id)
          if (!routeBands.some((band) => this.busBrowseSections(band).includes(sectionKey))) return false
        }
        return true
      })
      .map((route) => route.id)
  }

  busBrowseSection(band) {
    return this.busBrowseSections(band)[0] || null
  }

  busBrowseSections(band) {
    if (typeof band === "number" || band === "trunk" || band === "new_taipei_trunk") return [ "regular" ]
    // Taipei and New Taipei feeders (including 新北捷運 黃線/環狀, 三鶯, 安坑)
    // share the metro_bus fold — no separate Taipei / New Taipei split.
    if ([ "color_hong", "color_lan", "color_lu", "color_zong", "color_ju",
      "color_huang", "sanying", "k", "pilot" ].includes(band)) {
      return [ "metro_bus" ]
    }
    if ([ "s", "f_series", "civic_minibus" ].includes(band)) return [ "minibus" ]
    if ([ "commuter", "nh", "nk" ].includes(band)) return [ "specialty" ]
    return []
  }

  busFSeriesNamed(ref) {
    const text = String(ref || "").replace(/（[^）]*）|\([^)]*\)$/u, "").trim()
    return [
      "吉林線",
      "直潭里線",
      "貢寮區學生專車",
      "塗潭平日線",
      "塗潭假日線",
      "福連線",
      "龍崗線"
    ].includes(text)
  }

  busBrowseBandKey(ref, cityId = null) {
    const band = this.busBrowseBand(ref, cityId)
    if (typeof band === "number") return String(band)
    return String(band || "other")
  }

  busBrowseBandKeys(ref, cityId = null) {
    return this.busBrowseBands(ref, cityId).map((band) => (
      typeof band === "number" ? String(band) : String(band || "other")
    ))
  }

  busTouristNameRoute(ref) {
    return /臺?北觀光巴士/.test(String(ref || "").trim())
  }

  busTouristNumberedRoute(ref) {
    const text = String(ref || "").trim()
    return /^115(?:平日)?$/.test(text) || /^177/.test(text) || text.includes("瑞芳觀光")
  }

  busEventNameRoute(ref) {
    return String(ref || "").trim().startsWith("新九號停車場")
  }

  busEventNumberedRoute(ref) {
    return String(ref || "").includes("花季專車")
  }

  busExpressNameRoute(ref) {
    const text = String(ref || "").trim()
    if (text.includes("內科快線")) return false
    if (/[（(]快[)）]/.test(text)) return true
    return text.includes("快") && this.busOdPlaceLabel(text)
  }

  busExpressNumberedRoute(ref) {
    const text = String(ref || "").trim()
    if (text.includes("內科")) return false
    return /^\d+.*快/.test(text)
  }

  busLeapfrogNumberedRoute(ref) {
    return /^\d+.*跳蛙/.test(String(ref || "").trim())
  }

  busCommuterNumberedRoute(ref) {
    return /^\d+.*通勤/.test(String(ref || "").trim())
  }

  busNewTaipeiTrunkRoute(ref, cityId = null) {
    if (cityId && cityId !== "NewTaipei" && cityId !== "Taipei") return false
    const text = String(ref || "").replace(/（[^）]*）|\([^)]*\)$/u, "").trim()
    if (!text) return false
    const bases = [
      "57", "99", "264", "624", "637", "656", "667", "704", "705", "706", "788", "791", "795",
      "813", "819", "849", "857", "860", "862", "880", "923", "936", "981", "982",
      "橘5", "藍15", "紅22", "藍22", "藍38"
    ]
    return bases.some((base) => text === base || (text.startsWith(base) && !/^\d/.test(text.slice(base.length))))
  }

  busBrowseBands(ref, cityId = null) {
    const primary = this.busBrowseBand(ref, cityId)
    const bands = [ primary ]
    if (this.busTouristNumberedRoute(ref) && primary !== "taipei_tourist") bands.push("taipei_tourist")
    if (this.busEventNumberedRoute(ref) && primary !== "taipei_tourist") bands.push("taipei_tourist")
    if (this.busExpressNumberedRoute(ref) && primary !== "express") bands.push("express")
    if (this.busLeapfrogNumberedRoute(ref) && primary !== "leapfrog") bands.push("leapfrog")
    if (this.busCommuterNumberedRoute(ref) && primary !== "commuter") bands.push("commuter")
    if (this.busNewTaipeiTrunkRoute(ref, cityId) && primary !== "new_taipei_trunk") bands.push("new_taipei_trunk")
    return bands
  }

  busBrowsePath(route) {
    const cityId = route?.city_id
    if (!cityId) return ""

    const ui = window.MAP_BUS_UI || {}
    const parts = []

    if (cityId === "InterCity") {
      parts.push(ui.cities?.InterCity || cityId)
      const operator = this.localizedName(route.operator, route.operator_en)
      if (operator) parts.push(operator)
    } else {
      parts.push(ui.cities?.[cityId] || cityId)
      const band = this.busBrowseBand(route.ref, cityId)
      const sections = this.busBrowseSections(band)
      ;[ ...sections ].reverse().forEach((section) => {
        const sectionLabel = ui.sections?.[section]
        if (sectionLabel) parts.push(sectionLabel)
      })
      const bandLabel = this.busBrowseBandLabel(band)
      if (bandLabel) parts.push(bandLabel)
    }

    return parts.filter(Boolean).join(" › ")
  }

  busBrowseBandLabel(band) {
    const ui = window.MAP_BUS_UI || {}
    if (typeof band === "number") {
      if (band === 0) return "0-99"
      if (band >= 1000) return "1000+"
      return `${band}-${band + 99}`
    }
    if (!band || band === "other") return ui.other_band || ""
    return ui.bands?.[band] || ui.other_band || String(band)
  }

  busBrowseBand(ref, cityId = null) {
    const text = String(ref || "").trim()
    if (!text) return "other"

    if (cityId === "Keelung" && /^[RT]/i.test(text)) return "keelung_tr"
    if (cityId === "Taoyuan" && /^(?:BR|GR\d*)$/.test(text)) return "metro_feeder"
    if (cityId === "Taoyuan" && /^(?:NL|SL)$/.test(text)) return "loop_line"

    // Before color prefixes so 藍海2線先導公車 is not folded into 捷運藍線接駁.
    if (text.includes("先導")) return "pilot"

    const taoyuanColorLine = cityId === "Taoyuan" && /^[紅綠黃]線$/.test(text)
    if (!taoyuanColorLine) {
      const colorBands = {
        "紅": "color_hong",
        "藍": "color_lan",
        "綠": "color_lu",
        "棕": "color_zong",
        "橘": "color_ju",
        "黃": "color_huang"
      }
      for (const [prefix, band] of Object.entries(colorBands)) {
        if (text.startsWith(prefix)) return band
      }
    }

    if (/^小\d/.test(text)) return "s"
    if (text.startsWith("安坑")) return "k"
    if (text.startsWith("三鶯")) return "sanying"
    // F652…, 幸福巴士F652延伸線, and named New Taipei community buses without an F code.
    if (/(?<![A-Za-z])F\d/i.test(text) || this.busFSeriesNamed(text)) return "f_series"
    if (text.includes("南軟")) return "nk"
    if (text.includes("內科快線") || text.includes("內科通勤") || text.includes("雙園巴士")) return "nh"
    if (/臺?北觀光巴士/.test(text)) return "taipei_tourist"
    // 通勤11… stay here; 606通勤 / 907通勤 stay in 6xx/9xx as primary and dual-list.
    if (text.includes("通勤") && !this.busCommuterNumberedRoute(text)) return "commuter"
    if (text.includes("市民小巴")) return "civic_minibus"
    if (text.includes("幹線")) return "trunk"
    if (cityId === "Taoyuan" && /^\d+/.test(text)) {
      const number = Number.parseInt(text, 10)
      if (number >= 1 && number <= 100) return "taoyuan_trunk"
    }
    if (cityId === "Taoyuan" && /^50[1-6](?!\d)/.test(text)) return "taoyuan_tourist"
    if (cityId === "Taoyuan" && /^L/i.test(text)) return "taoyuan_free"
    if (cityId === "Taoyuan" && /^T/i.test(text)) return "taoyuan_xingfu"
    // Greater Taipei odds and ends share one 其他 band (北士科、懷恩、貓空、兒樂…).
    if (text.includes("貓空")) return "other"
    if (text.startsWith("北士科") || /^BS1$/i.test(text)) return "other"
    if (text.includes("懷恩")) return "other"
    if (text.startsWith("兒樂")) return "other"
    if (text.includes("安芯")) return "other"
    if (text.startsWith("新北市政府-三重")) return "other"
    // 活動專車 shares the 觀光巴士、活動專車 fold with sightseeing buses.
    if (text.startsWith("新九號停車場")) return "taipei_tourist"
    // 景美-榮總(快) — before OD leapfrog so the dash does not swallow them.
    if (this.busExpressNameRoute(text)) return "express"
    // 853跳蛙 / 939跳蛙 stay in 8xx/9xx as primary; dual-listed under 跳蛙 via busBrowseBands.
    if (text.includes("跳蛙") && !this.busLeapfrogNumberedRoute(text)) return "leapfrog"
    // Pure-text OD (三重-內科 / 湯泉-十四張-大坪林) → 跳蛙公車.
    if (this.busOdPlaceLabel(text)) return "leapfrog"

    const stripped = text.replace(/（[^）]*）|\([^)]*\)$/u, "")
    // 982直達新埔線 keeps a trailing 線 in TDX but belongs with 900–999, not 地區線.
    if (/線$/u.test(stripped) && !/^\d/u.test(stripped)) return "named_line"
    const number = text.match(/\d+/)?.[0]
    if (!number) return "other"
    const value = Number.parseInt(number, 10)
    if (!Number.isFinite(value)) return "other"
    if (value >= 1000) return 1000
    return Math.floor(value / 100) * 100
  }

  busOdPlaceLabel(ref) {
    const text = String(ref || "").trim()
    if (!/[-－—]/.test(text)) return false
    if (/^[\dA-Za-z]/.test(text)) return false
    return true
  }

  syncRouteGroupCheckboxes() {
    if (!this.hasRouteGroupCheckboxTarget) return

    this.routeGroupCheckboxTargets.forEach((checkbox) => {
      const routeIds = this.routeIdsForRouteGroupCheckbox(checkbox)
      this.syncRouteGroupCheckbox(checkbox, routeIds)
    })
  }

  routeIdsForRouteGroupCheckbox(checkbox) {
    const group = checkbox.dataset.mapBusGroupParam
    if (group) return this.routeIdsForBusGroup(group)

    const city = checkbox.dataset.mapBusCityParam
    const band = checkbox.dataset.mapBusBandParam
    const section = checkbox.dataset.mapBusSectionParam
    const operatorId = checkbox.dataset.mapBusOperatorParam
    if (city || band || section || operatorId) {
      return this.routeIdsForBusScope({ city, band, section, operatorId })
    }

    return this.routeIdsFromParam(checkbox.dataset.mapRouteIdsParam)
  }

  // A partly-selected (dash) group clears first; the next click selects all.
  routeIdsPartlyVisible(routeIds) {
    const shown = routeIds.filter((routeId) => this.layerVisible[routeId]).length
    return shown > 0 && shown < routeIds.length
  }

  async toggleRouteGroup(event) {
    event.preventDefault()
    event.stopPropagation()

    const checkbox = event.currentTarget
    let visible = Boolean(checkbox.checked)

    if (!this.mapReady || !this.map) {
      checkbox.checked = false
      return
    }

    await this.ensureBusManifest()

    const group = event.params.busGroup || checkbox.dataset.mapBusGroupParam
    const city = event.params.busCity || checkbox.dataset.mapBusCityParam
    const band = event.params.busBand || checkbox.dataset.mapBusBandParam
    const section = event.params.busSection || checkbox.dataset.mapBusSectionParam
    const operatorId = event.params.busOperator || checkbox.dataset.mapBusOperatorParam
    const routeIds = group
      ? this.routeIdsForBusGroup(group)
      : (city || band || section || operatorId)
        ? this.routeIdsForBusScope({ city, band, section, operatorId })
        : this.routeIdsFromParam(event.params.routeIds || checkbox.dataset.mapRouteIdsParam)

    if (routeIds.length === 0) {
      checkbox.checked = false
      return
    }
    if (this.routeIdsPartlyVisible(routeIds)) visible = false

    // Disabling the active checkbox mid-change can revert checked state in some browsers.
    this.setLayerControlsDisabled(true)
    checkbox.disabled = false
    checkbox.checked = visible

    try {
      await this.setRouteLayersVisible(routeIds, visible, {
        fitBounds: visible && routeIds.length <= BUS_BULK_FIT_BOUNDS_MAX,
        afterSync: () => {
          this.syncRouteGroupCheckboxes()
          this.syncAllTransitCheckboxes()
        }
      })
      checkbox.checked = visible
        ? routeIds.every((routeId) => this.layerVisible[routeId])
        : false
      checkbox.indeterminate = visible && !checkbox.checked &&
        routeIds.some((routeId) => this.layerVisible[routeId])
    } finally {
      this.setLayerControlsDisabled(false)
    }
  }

  async toggleMetroSystem(event) {
    event.preventDefault()

    const checkbox = event.currentTarget
    const systemId = event.params.metroSystem

    if (!this.mapReady || !this.map) {
      checkbox.checked = false
      return
    }

    const routeIds = this.routeIdsForSystem(systemId)
    if (routeIds.length === 0) {
      checkbox.checked = false
      return
    }
    const visible = checkbox.checked && !this.routeIdsPartlyVisible(routeIds)
    checkbox.checked = visible

    this.setLayerControlsDisabled(true)

    try {
      if (visible) {
        for (const routeId of routeIds) {
          await this.showLayer(routeId, { fitBounds: false })
        }

        this.fitVisibleRouteBounds()
      } else {
        routeIds.forEach((routeId) => {
          this.hideLayerWithCheckbox(routeId, this.checkboxForLayer(routeId))
        })
      }

      this.syncMetroSystemCheckbox(systemId)
      if (systemId === "tra") this.syncAllTraCheckbox()
      this.syncAllMetroCheckbox()
      this.syncAllTransitCheckbox()
      this.updateOutOfStationTransfers()
    } finally {
      this.setLayerControlsDisabled(false)
    }
  }

  async toggleAllTra(event) {
    event.preventDefault()

    const checkbox = event.currentTarget

    if (!this.mapReady || !this.map) {
      checkbox.checked = false
      return
    }

    const routeIds = this.allTraRouteIds()
    if (routeIds.length === 0) {
      checkbox.checked = false
      return
    }
    const visible = checkbox.checked && !this.routeIdsPartlyVisible(routeIds)
    checkbox.checked = visible

    await this.setAllTraLayersVisible(visible, { fitBounds: visible })
  }

  async toggleAllMetro(event) {
    event.preventDefault()

    const checkbox = event.currentTarget

    if (!this.mapReady || !this.map) {
      checkbox.checked = false
      return
    }

    const routeIds = this.allMetroRouteIds()
    if (routeIds.length === 0) {
      checkbox.checked = false
      return
    }
    const visible = checkbox.checked && !this.routeIdsPartlyVisible(routeIds)
    checkbox.checked = visible

    await this.setAllMetroLayersVisible(visible, { fitBounds: visible })
  }

  indexStationCoordinates(routeId, data) {
    const L = window.L
    const aliasIds = DANHAI_LAYER_IDS.has(routeId)
      ? [ routeId, DANHAI_SCHEDULE_ROUTE_ID ]
      : [ routeId ]

    ;(data.features || []).forEach((feature) => {
      const featureType = feature.properties?.feature_type
      if (featureType !== "station" && featureType !== "airport") return

      const ref = feature.properties.ref
      const coordinates = feature.geometry?.coordinates
      if (!ref || !coordinates) return

      const latlng = L.latLng(coordinates[1], coordinates[0])
      const name = this.featureDisplayName(feature)

      aliasIds.forEach((indexRouteId) => {
        this.coordinateIndexRefs(indexRouteId, ref).forEach((stationRef) => {
          this.stationCoordinatesByKey[this.stationKey(indexRouteId, stationRef)] = latlng
          if (name) this.stationNameByKey[this.stationKey(indexRouteId, stationRef)] = name
        })
        this.transferStationRefs(ref).forEach((stationRef) => {
          if (name) this.stationNameByKey[this.stationKey(indexRouteId, stationRef)] ||= name
        })
      })
    })
  }

  reindexVisibleStationCoordinates() {
    this.visibleRouteLayerIds().forEach((layerId) => {
      this.routesToLoad(layerId).forEach((route) => {
      const file = route.file || route.url
      const data = file ? this.geoJSONDataByUrl[file] : null
      if (data) this.indexStationCoordinates(route.id, this.displayGeoJSON(data, route))
      })
    })
  }

  clearStationCoordinatesForRoutes(routes) {
    routes.forEach((route) => {
      const file = route.file || route.url
      const data = file ? this.geoJSONDataByUrl[file] : null
      if (!data) return

      ;(data.features || []).forEach((feature) => {
        const featureType = feature.properties?.feature_type
        if (featureType !== "station" && featureType !== "airport") return

        this.coordinateIndexRefs(route.id, feature.properties?.ref).forEach((stationRef) => {
          delete this.stationCoordinatesByKey[this.stationKey(route.id, stationRef)]
          delete this.stationNameByKey[this.stationKey(route.id, stationRef)]
        })
        this.transferStationRefs(feature.properties?.ref).forEach((stationRef) => {
          delete this.stationNameByKey[this.stationKey(route.id, stationRef)]
        })
      })
    })
  }

  latLngFromStationFeature(feature) {
    const coordinates = feature.geometry?.coordinates
    if (!coordinates) return null

    return window.L.latLng(coordinates[1], coordinates[0])
  }

  stationLatLngFromCachedRoute(routeId, ref) {
    const route = this.findRoute(routeId)
    const file = route?.file || route?.url
    const data = file ? this.geoJSONDataByUrl[file] : null
    if (!data) return null

    const displayData = this.displayGeoJSON(data, route)

    for (const feature of displayData.features || []) {
      const featureType = feature.properties?.feature_type
      if (featureType !== "station" && featureType !== "airport") continue

      const stationRefs = this.transferStationRefs(feature.properties?.ref)
      if (!stationRefs.includes(ref)) continue

      return this.latLngFromStationFeature(feature)
    }

    return null
  }

  stationKey(routeId, ref) {
    return `${routeId}:${ref}`
  }

  stationLatLng(routeId, ref) {
    if (!routeId || !ref) return null

    const direct = this.stationCoordinatesByKey[this.stationKey(routeId, ref)]
    if (direct) return direct

    for (const stationRef of this.transferStationRefs(ref)) {
      const latlng = this.stationCoordinatesByKey[this.stationKey(routeId, stationRef)]
      if (latlng) return latlng
    }

    return this.stationLatLngFromCachedRoute(routeId, ref)
  }

  updateOutOfStationTransfers() {
    const L = window.L
    const group = this.outOfStationTransferGroup

    if (!group || !this.map) return

    this.reindexVisibleStationCoordinates()
    group.clearLayers()

    this.outOfStationTransfers.forEach((transfer) => {
      const latlngs = (transfer.endpoints || [])
        .map((endpoint) => this.visibleTransferEndpointLatLng(endpoint))
        .filter(Boolean)

      if (latlngs.length < 2) return

      const kind = this.transferKind(transfer)
      const layers = this.transferConnectionLayers(latlngs, kind)

      layers.forEach((layer) => {
        if (transfer.label) {
          layer.bindPopup(this.transferPopupHtml(transfer.label, kind))
        }
        group.addLayer(layer)
      })
    })

    if (group.getLayers().length > 0) {
      if (!this.map.hasLayer(group)) group.addTo(this.map)
      group.bringToFront()
    } else if (this.map.hasLayer(group)) {
      this.map.removeLayer(group)
    }

    this.updateCrossSystemInStationTransfers()
    this.updateInStationTransferMarkers()
    this.updateMetroDepots()
    this.updateBusDepots()
  }

  isRouteLayerVisible(routeId) {
    if (!routeId) return false

    return Boolean(this.layerVisible[routeId])
  }

  // Resolve a transfer end on the catalog route, then same-system siblings.
  // TRA 高雄 is listed on pingtung_line but also lives on western_trunk_south.
  // Do not cross systems: Taipei R16 士林 ≠ Kaohsiung R16 左營.
  visibleTransferEndpointLatLng(endpoint) {
    if (!endpoint?.ref) return null

    for (const routeId of this.transferEndpointRouteIds(endpoint)) {
      if (!this.layerVisible[routeId]) continue

      const latlng = this.stationLatLng(routeId, endpoint.ref)
      if (latlng) return latlng
    }

    return null
  }

  transferEndpointRouteIds(endpoint) {
    const preferred = endpoint.route_id
    if (!preferred) return this.visibleRouteLayerIds()

    const systemId = this.manifestSystemForRoute(preferred)
    if (!systemId) return [ preferred ]

    return [ preferred, ...this.routeIdsForSystem(systemId).filter((routeId) => routeId !== preferred) ]
  }

  updateMetroDepots() {
    const L = window.L
    const group = this.metroDepotGroup

    if (!group || !this.map) return

    group.clearLayers()

    this.metroDepots.forEach((depot) => {
      if (depot.lon == null || depot.lat == null) return
      if (!depot.routes?.some((routeId) => this.isRouteLayerVisible(routeId))) return

      const color = this.depotDisplayColor(depot) || "#64748B"
      const marker = this.metroDepotMarkerAt(L.latLng(depot.lat, depot.lon), color)

      this.renderDepotTrackLinks(depot, color)

      const gradeNote = depot.grade ? `<br><span style="opacity:0.8">${this.depotGradeLabel(depot.grade)}</span>` : ""
      const routeNames = this.depotRouteNames(depot)
      const routeNote = routeNames.length > 0
        ? `<br><span style="opacity:0.8">${this.t("depot.serving_routes", { routes: routeNames.join(this.t("list_sep")) })}</span>`
        : ""

      marker.bindPopup(
        `<strong>${depot.name}</strong>${gradeNote}${routeNote}<br><span style="opacity:0.8">${this.t("depot.vehicle_base")}</span>`
      )

      group.addLayer(marker)
    })

    if (group.getLayers().length > 0) {
      if (!this.map.hasLayer(group)) group.addTo(this.map)
      group.bringToFront()
    } else if (this.map.hasLayer(group)) {
      this.map.removeLayer(group)
    }
  }

  updateBusDepots() {
    const L = window.L
    const group = this.busDepotGroup

    if (!group || !this.map) return

    group.clearLayers()

    const selectedRouteId = this.initialRouteIdValue || this.selectedRouteId
    const showDepots = Boolean(selectedRouteId) && this.isRouteLayerVisible(selectedRouteId)

    ;(showDepots ? this.busDepots || [] : []).forEach((depot) => {
      if (depot.lon == null || depot.lat == null) return
      if (!depot.routes?.includes(selectedRouteId)) return

      const color = this.busDepotDisplayColor(depot) || "#2563eb"
      const marker = this.busDepotMarkerAt(L.latLng(depot.lat, depot.lon), color)
      const routeNames = this.busDepotRouteNames(depot)
      const routeNote = routeNames.length > 0
        ? `<br><span style="opacity:0.8">${this.t("depot.serving_routes", { routes: routeNames.join(this.t("list_sep")) })}</span>`
        : ""

      marker.bindPopup(
        `<strong>${this.escapeHtml(depot.name)}</strong>${routeNote}<br><span style="opacity:0.8">${this.escapeHtml(this.t("depot.bus_dispatch"))}</span>`
      )

      group.addLayer(marker)
    })

    if (group.getLayers().length > 0) {
      if (!this.map.hasLayer(group)) group.addTo(this.map)
      group.bringToFront()
    } else if (this.map.hasLayer(group)) {
      this.map.removeLayer(group)
    }
  }

  busDepotDisplayColor(depot) {
    for (const routeId of depot.routes || []) {
      const color = this.findRoute(routeId)?.color
      if (color) return color
    }
    return null
  }

  busDepotRouteNames(depot) {
    return (depot.routes || [])
      .map((routeId) => this.routeDisplayName(this.findRoute(routeId)) || routeId)
      .filter(Boolean)
  }

  busDepotMarkerAt(latlng, color) {
    const L = window.L
    const safeColor = this.escapeHtml(color || "#2563eb")
    const html = `<div class="bus-depot-marker" aria-hidden="true" style="--depot-color:${safeColor}"></div>`
    return L.marker(latlng, {
      icon: L.divIcon({
        className: "bus-depot-icon",
        html,
        iconSize: [ 16, 16 ],
        iconAnchor: [ 8, 8 ]
      }),
      interactive: true,
      keyboard: false
    })
  }

  renderDepotTrackLinks(depot, color) {
    const L = window.L
    const group = this.metroDepotGroup
    if (!group || !this.map) return

    const links = depot.track_links || []

    links.forEach((link) => {
      if (!link?.route_id || !this.isRouteLayerVisible(link.route_id)) return
      if (!Array.isArray(link.coordinates) || link.coordinates.length < 2) return
      if (this.depotSpurInRouteGeojson(depot.id, link.route_id)) return

      const latlngs = link.coordinates.map(([ lon, lat ]) => L.latLng(lat, lon))
      const line = L.polyline(latlngs, {
        color: color || "#64748B",
        weight: 4,
        opacity: 0.85,
        lineCap: "round",
        lineJoin: "round",
        className: "depot-track-link"
      })

      group.addLayer(line)
    })
  }

  depotSpurInRouteGeojson(depotId, routeId) {
    const route = this.findRoute(routeId)
    const file = route?.file || route?.url
    const data = file ? this.geoJSONDataByUrl[file] : null
    if (!data?.features) return false

    return data.features.some((feature) => (
      feature.properties?.feature_type === "depot_spur" &&
      feature.properties?.depot_id === depotId
    ))
  }

  depotDisplayColor(depot) {
    const trackRouteId = depot.track_links?.[0]?.route_id
    if (trackRouteId && this.isRouteLayerVisible(trackRouteId)) {
      const color = this.routeDisplayColor(this.findRoute(trackRouteId))
      if (color) return color
    }

    for (const routeId of depot.routes || []) {
      if (!this.isRouteLayerVisible(routeId)) continue
      const color = this.routeDisplayColor(this.findRoute(routeId))
      if (color) return color
    }

    for (const routeId of depot.routes || []) {
      const color = this.routeDisplayColor(this.findRoute(routeId))
      if (color) return color
    }

    return null
  }

  depotRouteNames(depot) {
    if (depot.id?.startsWith("tra_")) return []

    return (depot.routes || [])
      .map((routeId) => this.routeDisplayName(this.findRoute(routeId)))
      .filter(Boolean)
  }

  depotGradeLabel(grade) {
    const translated = this.t(`depot.grades.${grade}`)
    if (translated && translated !== `depot.grades.${grade}`) return translated

    return this.t("depot.suffix", { grade })
  }

  metroDepotMarkerAt(latlng, color) {
    const L = window.L
    const safeColor = color || "#64748B"
    const html = `<div class="metro-depot-marker" aria-hidden="true" style="--depot-color:${safeColor}"></div>`

    return L.marker(latlng, {
      icon: L.divIcon({
        className: "metro-depot-icon",
        html,
        iconSize: [ 16, 16 ],
        iconAnchor: [ 8, 8 ]
      }),
      pane: this.stationMarkerPane,
      zIndexOffset: 430
    })
  }

  isInStationTransferRef(ref, routeId = null) {
    return this.isInSystemInStationTransferRef(ref, routeId) || this.isCrossSystemTransferRef(ref)
  }

  isInSystemInStationTransferRef(ref, routeId = null) {
    const parts = this.transferStationRefs(ref)
    if (parts.length <= 1) return false
    if (this.isAirportMrtExpressStop(ref)) return false
    if (this.isKaohsiungCrossRouteTransferRef(ref)) return false
    if (this.isDeclaredOutOfStationTransferRef(ref)) return false

    return this.transferSystemIds(ref).length <= 1
  }

  // Combined refs like BR01;G1 are walk transfers between separate platforms, not ovals.
  isDeclaredOutOfStationTransferRef(ref) {
    const parts = this.transferStationRefs(ref)
    if (parts.length <= 1) return false

    return (this.outOfStationTransfers || []).some((transfer) => {
      const endpointRefs = new Set()

      ;(transfer.endpoints || []).forEach((endpoint) => {
        this.transferStationRefs(endpoint.ref).forEach((stationRef) => endpointRefs.add(stationRef))
      })

      return parts.every((part) => endpointRefs.has(part))
    })
  }

  isCrossSystemTransferRef(ref) {
    const parts = this.transferStationRefs(ref)
    if (parts.length <= 1) return false
    if (this.isAirportMrtExpressStop(ref)) return false
    if (this.isDeclaredOutOfStationTransferRef(ref)) return false

    return this.transferSystemIds(ref).length > 1 || this.isKaohsiungCrossRouteTransferRef(ref)
  }

  // Circular LRT and Kaohsiung MRT share a system id but use separate platforms (e.g. C14/O1 哈瑪星).
  isKaohsiungCrossRouteTransferRef(ref) {
    const parts = this.transferStationRefs(ref)
    if (parts.length !== 2) return false

    const routeIds = new Set(
      parts.map((part) => this.routeIdForStationRefPart(part, parts)).filter(Boolean)
    )

    if (routeIds.size <= 1) return false

    return Array.from(routeIds).every((routeId) => this.manifestSystemForRoute(routeId) === "kaohsiung_metro")
  }

  manifestRouteIdsForStationRefPart(part) {
    if (!part) return []

    const routeIds = []

    for (const routes of Object.values(this.routesManifest)) {
      if (!Array.isArray(routes)) continue

      for (const route of routes) {
        if (!this.stationRefMatchesRoute(part, route.ref, route.id)) continue

        routeIds.push(route.id)
      }
    }

    return routeIds
  }

  isZhongheStationRefPart(part) {
    if (!part) return false

    return /^O(?:0[1-9]|10|11|1[2-9]|2[0-1]|5[0-4])$/i.test(part)
  }

  routeIdForStationRefPartInTransfer(part, parts) {
    const sibling = parts.find((candidate) => candidate !== part)
    if (!sibling) return null

    const siblingRouteIds = this.manifestRouteIdsForStationRefPart(sibling)
    const partRouteIds = this.manifestRouteIdsForStationRefPart(part)
    const siblingSystems = new Set(
      siblingRouteIds.map((routeId) => this.manifestSystemForRoute(routeId)).filter(Boolean)
    )

    if (this.isZhongheStationRefPart(sibling) && siblingRouteIds.includes("zhonghe_xinlu")) {
      if (this.isZhongheStationRefPart(part)) return "zhonghe_xinlu"

      const partnerRouteId = partRouteIds.find(
        (routeId) => routeId !== "zhonghe_xinlu" && this.manifestSystemForRoute(routeId) === "taipei_metro"
      )
      if (partnerRouteId) return partnerRouteId
    }

    if (siblingSystems.has("taipei_metro") && this.isZhongheStationRefPart(part)) {
      return "zhonghe_xinlu"
    }

    if (/^O1$/i.test(part) && siblingRouteIds.includes("circular_lrt")) return "orange_line"
    if (/^C\d/i.test(part) && siblingRouteIds.includes("orange_line")) return "circular_lrt"

    if (/^G[1-6]$/i.test(part) && partRouteIds.includes("maokong_gondola") &&
        (siblingRouteIds.includes("wenhu_line") || /^BR\d/i.test(sibling))) {
      return "maokong_gondola"
    }
    if (/^BR\d/i.test(part) && partRouteIds.includes("wenhu_line") &&
        (siblingRouteIds.includes("maokong_gondola") || /^G[1-6]$/i.test(sibling))) {
      return "wenhu_line"
    }

    const kaohsiungSiblingRouteIds = siblingRouteIds.filter(
      (routeId) => this.manifestSystemForRoute(routeId) === "kaohsiung_metro"
    )
    const siblingIsTaipeiZhongheO = this.isZhongheStationRefPart(sibling) && siblingRouteIds.includes("zhonghe_xinlu")
    if (!siblingIsTaipeiZhongheO) {
      if (/^R\d/i.test(part) && kaohsiungSiblingRouteIds.includes("orange_line") && partRouteIds.includes("red_line")) {
        return "red_line"
      }
      if (/^O\d/i.test(part) && !this.isZhongheStationRefPart(part) &&
          kaohsiungSiblingRouteIds.includes("red_line") && partRouteIds.includes("orange_line")) {
        return "orange_line"
      }
    }

    return null
  }

  routeIdForStationRefPart(part, contextParts = null) {
    if (!part) return null

    const transferParts = contextParts || (part.includes(";") ? this.transferStationRefs(part) : [ part ])
    if (transferParts.length === 2) {
      const contextualRouteId = this.routeIdForStationRefPartInTransfer(part, transferParts)
      if (contextualRouteId) return contextualRouteId
    }

    for (const routes of Object.values(this.routesManifest)) {
      if (!Array.isArray(routes)) continue

      for (const route of routes) {
        if (!this.stationRefMatchesRoute(part, route.ref, route.id)) continue

        return route.id
      }
    }

    return null
  }

  transferSystemIds(ref) {
    const parts = this.transferStationRefs(ref)
    const systemIds = new Set()

    parts.forEach((part) => {
      const routeId = this.routeIdForStationRefPart(part, parts)
      const systemId = routeId ? this.manifestSystemForRoute(routeId) : this.systemIdForStationRefPart(part)
      if (systemId) systemIds.add(systemId)
    })

    return Array.from(systemIds)
  }

  systemIdForStationRefPart(part) {
    if (!part) return null
    if (/^\d{3,4}(-[A-Z]+)?$/.test(part)) return "tra"
    if (/^\d{2}$/.test(part)) return "hsr"

    for (const routes of Object.values(this.routesManifest)) {
      if (!Array.isArray(routes)) continue

      for (const route of routes) {
        if (!this.stationRefMatchesRoute(part, route.ref, route.id)) continue

        return this.manifestSystemForRoute(route.id)
      }
    }

    return "other"
  }

  inStationTransferMarkerKey(ref, routeId = null) {
    const parts = this.transferStationRefs(ref)
    const traRef = parts.find((part) => /^\d{3,4}(-[A-Z]+)?$/.test(part))
    if (traRef) {
      const numericRef = traRef.match(/^(\d+)/)?.[1]
      if (numericRef) return `hub:tra:${numericRef}`
    }

    if (parts.length > 1) return parts.slice().sort().join(";")

    if (routeId && this.isTraRoute(routeId)) {
      const numericRef = this.traNumericStationRef(ref)
      if (numericRef) return `hub:tra:${numericRef}`
    }

    return ref || ""
  }

  shouldShowInStationTransferMarker(ref, routeId) {
    if (!this.isInSystemInStationTransferRef(ref, routeId)) return false

    // Only draw the oval when at least two participating lines are visible.
    // Otherwise wenhu-only views would show ovals for R/BL/G partners that are off.
    const visibleParts = this.transferStationRefs(ref).filter((part) => {
      return this.manifestRouteIdsForStationRefPart(part).some((id) => this.layerVisible[id])
    })

    return visibleParts.length >= 2
  }

  shouldHideStationForTransfer(ref, routeId = null) {
    // Only same-system in-station ovals replace the underlying station dots.
    // Cross-system hubs use class 2–4 connection lines and keep station markers.
    return this.shouldShowInStationTransferMarker(ref, routeId)
  }

  hiddenStationMarker(latlng) {
    const L = window.L

    return L.circleMarker(latlng, {
      radius: 0,
      opacity: 0,
      fillOpacity: 0,
      interactive: false,
      pane: this.stationMarkerPane
    })
  }

  updateInStationTransferMarkers() {
    const L = window.L
    const group = this.inStationTransferGroup

    if (!group || !this.map) return

    group.clearLayers()

    const transfersByKey = new Map()

    this.visibleRouteLayerIds().forEach((layerId) => {
      this.routesToLoad(layerId).forEach((route) => {
        if (!this.layerVisible[route.id]) return

        const file = route.file || route.url
        const data = file ? this.geoJSONDataByUrl[file] : null
        if (!data) return

        const displayData = this.displayGeoJSON(data, route)

        ;(displayData.features || []).forEach((feature) => {
          if (feature.properties?.feature_type !== "station") return

          const ref = feature.properties?.ref
          if (!this.shouldShowInStationTransferMarker(ref, route.id)) return

          const key = this.inStationTransferMarkerKey(ref, route.id)
          if (!transfersByKey.has(key)) transfersByKey.set(key, feature)
        })
      })
    })

    transfersByKey.forEach((feature) => {
      const ref = feature.properties?.ref
      const name = this.featureDisplayName(feature)
      const stationRefs = this.transferStationRefs(ref)
      const coordinates = feature.geometry?.coordinates
      if (!coordinates) return

      const latlng = L.latLng(coordinates[1], coordinates[0])
      const lineColors = stationRefs
        .map((stationRef) => this.colorForStationRef(stationRef) || feature.properties?.color)
        .slice(0, 2)
      const snapPrefix = this.linePrefixForStationRef(stationRefs[0])
      const position = this.snapToTracks(latlng, snapPrefix)
      const marker = this.transferStationMarkerAt(position, lineColors)
      const label = ref ? `${ref} ${name}` : name

      marker.bindPopup(`<strong>${label}</strong><br><span style="opacity:0.8">${this.t("transfer.in_station")}</span>`)
      group.addLayer(marker)
    })

    if (group.getLayers().length > 0) {
      if (!this.map.hasLayer(group)) group.addTo(this.map)
      group.bringToFront()
    } else if (this.map.hasLayer(group)) {
      this.map.removeLayer(group)
    }
  }

  updateCrossSystemInStationTransfers() {
    const L = window.L
    const group = this.crossSystemInStationTransferGroup

    if (!group || !this.map) return

    group.clearLayers()

    const hubsByKey = new Map()

    this.visibleRouteLayerIds().forEach((layerId) => {
      this.routesToLoad(layerId).forEach((route) => {
        if (!this.layerVisible[route.id]) return

        const file = route.file || route.url
        const data = file ? this.geoJSONDataByUrl[file] : null
        if (!data) return

        const displayData = this.displayGeoJSON(data, route)

        ;(displayData.features || []).forEach((feature) => {
          if (feature.properties?.feature_type !== "station") return

          const ref = feature.properties?.ref
          if (!this.isCrossSystemTransferRef(ref)) return

          const key = this.inStationTransferMarkerKey(ref, route.id)
          if (!hubsByKey.has(key)) hubsByKey.set(key, feature)
        })
      })
    })

    // Cross-system hubs are class 2 (solid links), never class 1 ovals.
    // Skip pairs already declared in out_of_station_transfers.json.
    hubsByKey.forEach((feature, hubKey) => {
      const endpoints = this.crossSystemHubEndpoints(hubKey)
      if (endpoints.length < 2) return

      const name = this.featureDisplayName(feature)
      const label = name || this.t("transfer.cross_system")
      const note = this.transferNoteForKind("passage")

      for (let index = 0; index < endpoints.length - 1; index += 1) {
        const left = endpoints[index]
        const right = endpoints[index + 1]
        if (this.outOfStationTransferCoversRoutePair(left.routeId, right.routeId)) continue

        const layers = this.transferConnectionLayers([ left.latlng, right.latlng ], "passage")
        layers.forEach((layer) => {
          layer.bindPopup(`<strong>${label}</strong><br><span style="opacity:0.8">${note}</span>`)
          group.addLayer(layer)
        })
      }
    })

    if (group.getLayers().length > 0) {
      if (!this.map.hasLayer(group)) group.addTo(this.map)
      group.bringToFront()
    } else if (this.map.hasLayer(group)) {
      this.map.removeLayer(group)
    }
  }

  outOfStationTransferCoversRoutePair(routeIdA, routeIdB) {
    if (!routeIdA || !routeIdB) return false

    return (this.outOfStationTransfers || []).some((transfer) => {
      const routes = transfer.routes || []
      return routes.includes(routeIdA) && routes.includes(routeIdB)
    })
  }

  crossSystemHubEndpoints(hubKey) {
    const L = window.L
    const endpoints = []
    const systemsSeen = new Set()
    const routesSeen = new Set()

    this.visibleRouteLayerIds().forEach((layerId) => {
      this.routesToLoad(layerId).forEach((route) => {
        if (!this.layerVisible[route.id]) return

        const systemId = this.manifestSystemForRoute(route.id)
        if (!systemId) return

        const file = route.file || route.url
        const data = file ? this.geoJSONDataByUrl[file] : null
        if (!data) return

        const displayData = this.displayGeoJSON(data, route)

        for (const feature of displayData.features || []) {
          if (feature.properties?.feature_type !== "station") continue

          const ref = feature.properties?.ref
          if (!this.isCrossSystemTransferRef(ref)) continue
          if (this.inStationTransferMarkerKey(ref, route.id) !== hubKey) continue

          const crossRoute = this.isKaohsiungCrossRouteTransferRef(ref)
          const dedupeKey = crossRoute ? route.id : systemId
          const seen = crossRoute ? routesSeen : systemsSeen
          if (seen.has(dedupeKey)) continue

          const coordinates = feature.geometry?.coordinates
          if (!coordinates) continue

          const latlng = L.latLng(coordinates[1], coordinates[0])
          const stationRefs = this.transferStationRefs(ref)
          const routePart = stationRefs.find((part) => this.stationRefMatchesRoute(part, route.ref, route.id)) || stationRefs[0]
          const linePrefix = this.linePrefixForStationRef(routePart) || route.ref
          const position = this.snapToRouteTracks(latlng, route.id) ||
            this.snapToTracks(latlng, linePrefix) ||
            latlng

          endpoints.push({
            systemId,
            routeId: route.id,
            latlng: position,
            name: feature.properties?.name
          })
          seen.add(dedupeKey)
          break
        }
      })
    })

    return endpoints
  }

  fitVisibleRouteBounds() {
    if (!this.map) return

    const L = window.L
    const combined = L.featureGroup()

    this.visibleRouteLayerIds().forEach((layerId) => {
      const group = this.layerGroups[layerId]
      if (group && group.getLayers().length > 0) {
        combined.addLayer(group)
      }
    })

    ;[ this.outOfStationTransferGroup, this.crossSystemInStationTransferGroup, this.inStationTransferGroup, this.metroDepotGroup, this.busDepotGroup ].forEach((group) => {
      if (group && this.map.hasLayer(group) && group.getLayers().length > 0) {
        combined.addLayer(group)
      }
    })

    if (combined.getLayers().length === 0) return

    try {
      const bounds = combined.getBounds()
      if (bounds.isValid()) {
        this.map.fitBounds(bounds.pad(0.1), { maxZoom: 11 })
      }
    } catch (error) {
      console.warn("Could not fit bounds for visible routes", error)
    }
  }

  bumpLayerGeneration(layerId) {
    this.layerLoadGeneration[layerId] = (this.layerLoadGeneration[layerId] || 0) + 1
    return this.layerLoadGeneration[layerId]
  }

  isLayerGenerationCurrent(layerId, generation) {
    return this.layerLoadGeneration[layerId] === generation
  }

  async toggleLayer(event) {
    event.preventDefault()

    const checkbox = event.currentTarget
    const layerId = event.params.layer
    const visible = checkbox.checked

    if (!this.mapReady || !this.map) {
      checkbox.checked = false
      return
    }

    if (visible) {
      await this.showLayer(layerId, { checkbox, fitBounds: true })
    } else {
      this.hideLayerWithCheckbox(layerId, checkbox)
      if (this.isTraRoute(layerId)) {
        void this.refreshTraSharedStationLayers()
      }
    }

    const systemId = this.manifestSystemForRoute(layerId)
    if (systemId && METRO_SYSTEM_IDS.includes(systemId)) {
      this.syncMetroSystemCheckbox(systemId)
    } else if (systemId) {
      this.syncManifestSystemCheckbox(systemId)
      if (systemId === "tra") this.syncAllTraCheckbox()
    }

    this.syncAllMetroCheckbox()
    this.syncAllTraCheckbox()
    this.syncAllTransitCheckbox()
    this.syncRouteGroupCheckboxes()
    this.updateOutOfStationTransfers()
    if (this.findRoute(layerId)) {
      if (visible) {
        this.selectedRouteId = layerId
        this.syncRouteSelectionUI()
        await this.displayRouteStops(layerId)
      } else if (this.selectedRouteId === layerId) {
        this.selectedRouteId = null
        this.syncRouteSelectionUI()
        this.setRouteBrowserStopsOpen(false)
        this.applyRouteEmphasis()
      }
      void this.refreshVisibleParallelLayers()
    }
    this.syncRouteDisplayButton()
  }

  async cancelRouteDisplay(event) {
    event?.preventDefault?.()
    const routeId = this.selectedRouteId || this.initialRouteIdValue
    if (!routeId || !this.mapReady || !this.map) return

    const visible = Boolean(this.layerVisible[routeId])
    const checkbox = this.checkboxForLayer(routeId)
    if (checkbox) {
      checkbox.checked = !visible
      await this.toggleLayer({ preventDefault() {}, currentTarget: checkbox, params: { layer: routeId } })
      return
    }

    if (visible) {
      this.hideLayerWithCheckbox(routeId)
      if (this.selectedRouteId === routeId) {
        this.selectedRouteId = null
        this.syncRouteSelectionUI()
        this.setRouteBrowserStopsOpen(false)
        this.applyRouteEmphasis()
      }
      this.updateOutOfStationTransfers()
      void this.refreshVisibleParallelLayers()
    } else {
      await this.showLayer(routeId, { fitBounds: true })
      if (this.layerVisible[routeId]) {
        this.selectedRouteId = routeId
        this.syncRouteSelectionUI()
        await this.displayRouteStops(routeId)
      }
    }
    this.syncRouteDisplayButton()
  }

  syncRouteDisplayButton() {
    if (!this.hasCancelRouteDisplayTarget) return

    const routeId = this.selectedRouteId || this.initialRouteIdValue
    const visible = Boolean(routeId) && Boolean(this.layerVisible[routeId])
    this.cancelRouteDisplayTargets.forEach((button) => {
      const hideLabel = button.dataset.labelHide
      const showLabel = button.dataset.labelShow
      if (showLabel) {
        button.hidden = false
        button.textContent = visible ? hideLabel : showLabel
      } else {
        button.hidden = !visible
      }
    })
  }

  async showLayer(layerId, { checkbox = null, fitBounds = true, manageControl = true, deferSideEffects = false } = {}) {
    const control = checkbox || this.checkboxForLayer(layerId)
    if (!this.mapReady || !this.map) return

    this.ensureLayerGroup(layerId)

    const group = this.layerGroups[layerId]
    if (this.layerVisible[layerId] && group?.getLayers().length > 0) {
      if (control) control.checked = true
      if (!this.map.hasLayer(group)) group.addTo(this.map)
      if (fitBounds) this.fitLayerBounds(layerId)
      if (!deferSideEffects) {
        this.updateOutOfStationTransfers()
        this.applyRouteEmphasis()
        this.refreshStationLabels()
        this.scheduleBusArrowRefresh()
        if (this.simulationAt) this.scheduleVehicleRefresh()
      }
      return
    }

    const generation = this.bumpLayerGeneration(layerId)
    this.layerVisible[layerId] = true
    if (control) {
      control.checked = true
      if (manageControl) control.disabled = true
    }

    try {
      await this.loadLayer(layerId, generation)

      if (!this.isLayerGenerationCurrent(layerId, generation) || !this.layerVisible[layerId]) {
        return
      }

      const loadedGroup = this.layerGroups[layerId]
      if (!loadedGroup || loadedGroup.getLayers().length === 0) {
        this.hideLayer(layerId)
        if (control) this.resetLayerCheckbox(control, layerId)
        return
      }

      loadedGroup.addTo(this.map)
      if (fitBounds) this.fitLayerBounds(layerId)
      if (!deferSideEffects) {
        this.updateOutOfStationTransfers()
        this.applyRouteEmphasis()
        this.refreshStationLabels()
        this.scheduleBusArrowRefresh()
        if (this.routeIsBus(layerId)) this.scheduleBusOverlapRefresh()
        if (this.simulationAt) this.scheduleVehicleRefresh()
      }
    } catch (error) {
      console.error("Failed to load layer", layerId, error)
      this.hideLayer(layerId)
      if (control) this.resetLayerCheckbox(control, layerId)
    } finally {
      if (manageControl && control && this.mapReady) control.disabled = false
    }
  }

  hideLayerWithCheckbox(layerId, checkbox = null, { deferSideEffects = false } = {}) {
    const control = checkbox || this.checkboxForLayer(layerId)
    this.bumpLayerGeneration(layerId)
    this.hideLayer(layerId, { deferSideEffects })
    if (control) {
      control.checked = false
      control.disabled = false
    }
  }

  resetLayerCheckbox(checkbox, layerId) {
    this.layerVisible[layerId] = false
    checkbox.checked = false
  }

  hideLayer(layerId, { deferSideEffects = false } = {}) {
    this.layerVisible[layerId] = false

    const group = this.layerGroups[layerId]
    if (!group) return

    if (this.map.hasLayer(group)) {
      this.map.removeLayer(group)
    }

    group.clearLayers()
    if (this.simulationAt && !deferSideEffects) this.scheduleVehicleRefresh()

    this.clearStationCoordinatesForRoutes(this.routesToLoad(layerId))

    this.routesToLoad(layerId).forEach((route) => {
      if (route?.id) {
        delete this.routeTracksByRouteId[route.id]
        delete this.vehicleTracksByRouteId[route.id]
        delete this.routeChainage[route.id]
        delete this.hopChainage[route.id]
        this.stationKmCache?.clear()
      }
    })
    if (DANHAI_LAYER_IDS.has(layerId)) this.mergeDanhaiScheduleTracks()

    this.clearStationLabelsForLayer(layerId)
    if (!deferSideEffects) {
      this.updateOutOfStationTransfers()
      this.applyRouteEmphasis()
      this.refreshStationLabels()
      this.scheduleBusArrowRefresh()
      if (this.routeIsBus(layerId)) this.scheduleBusOverlapRefresh()
    }
  }

  async loadLayer(layerId, generation, { skipTraRefresh = false } = {}) {
    const group = this.layerGroups[layerId]
    if (!group) return

    // TRA ownership scan is unrelated to city-bus layers; skip it on bulk bus loads.
    if (!this.routeIsBus(layerId)) this.refreshTraSharedStationOwners()

    const metroRoutes = this.routesToLoad(layerId)
    const routes = metroRoutes.length > 0 ? metroRoutes : (this.routesManifest[layerId] || [])
    if (routes.length === 0) return

    const results = await Promise.allSettled(
      routes.map((route) => this.addRouteToGroup(route, layerId, generation))
    )

    if (!this.isLayerGenerationCurrent(layerId, generation)) return

    const failures = results.filter((result) => result.status === "rejected")
    if (failures.length > 0) {
      console.warn(`Layer ${layerId}: ${failures.length}/${results.length} routes failed to load`, failures)
    }

    if (group.getLayers().length === 0 && failures.length > 0) {
      throw failures[0].reason
    }

    if (!skipTraRefresh && this.isTraRoute(layerId)) {
      await this.refreshTraSharedStationLayers(layerId)
    }
  }

  async addRouteToGroup(route, layerId, generation) {
    const L = window.L
    const data = await this.fetchGeoJSON(route.file || route.url)

    if (!this.isLayerGenerationCurrent(layerId, generation) || !this.layerVisible[layerId]) return

    const group = this.layerGroups[layerId]
    if (!group) return

    const color = this.routeDisplayColor(route) || LAYER_COLORS[layerId] || "#666666"
    const routeRef = route.ref
    this.clearTerminalRolesFromGeoJSON(data)

    const displayData = this.displayGeoJSON(data, route)
    const renderData = this.cloneGeoJSONForRender(this.geoJSONForMapRender(displayData, route))
    this.clearTerminalRolesFromGeoJSON(renderData)
    this.tagIntercityBoardingRoles(renderData, route)

    this.cacheRouteTracks(route.id, displayData)
    this.indexStationCoordinates(route.id, displayData)

    const geoLayer = L.geoJSON(renderData, {
      style: (feature) => this.styleForFeature(feature, color, route),
      pointToLayer: (feature, latlng) => {
        if (this.shouldHideStationForTransfer(feature.properties?.ref, route.id)) {
          return this.hiddenStationMarker(latlng)
        }

        const markerLatLng = this.intercityBoardingLatLng(feature, latlng, route)
        return this.stationMarker(feature, markerLatLng, color, routeRef, route.id)
      },
      onEachFeature: (feature, layer) => {
        if (layer.options) layer.options.smoothFactor = ROUTE_LINE_SMOOTH_FACTOR

        if (route.id === "airport_mrt" || route.id === "airport_mrt_express") {
          const lineStyle = this.styleForFeature(feature, color, route)
          if (lineStyle.color && typeof layer.setStyle === "function") layer.setStyle(lineStyle)
        }

        this.registerStationLabel(feature, layer, route)
        this.bindFeaturePopup(feature, layer, route.id)
      }
    })

    if (!this.isLayerGenerationCurrent(layerId, generation) || !this.layerVisible[layerId]) return

    this.addJointColorOverlay(geoLayer, route)
    this.addPaleStrokeOutline(geoLayer, route, color)
    group.addLayer(geoLayer)
    // Outlines are stamped after the stroke; FeatureGroup.onAdd would paint
    // them on top. Restack once they have a renderer.
    this.restackPaleStrokeOutlines(geoLayer)

    if (layerId === "airport_mrt") this.bringAirportMrtCommuterLinesToFront(group)
  }

  clearTerminalRolesFromGeoJSON(data) {
    ;(data?.features || []).forEach((feature) => this.clearTerminalStationRoles([ feature ]))
  }

  // Highway coaches: first stop of a direction is 上客, last is 下客.
  tagIntercityBoardingRoles(data, route) {
    if (route?.city_id !== "InterCity") return

    const byDirection = new Map()
    ;(data?.features || []).forEach((feature) => {
      if (feature.properties?.feature_type !== "station") return
      const direction = String(feature.properties?.direction ?? "")
      if (!byDirection.has(direction)) byDirection.set(direction, [])
      byDirection.get(direction).push(feature)
    })

    byDirection.forEach((stations) => {
      if (stations.length === 0) return
      stations[0].properties = { ...stations[0].properties, boarding_role: "board" }
      if (stations.length > 1) {
        stations[stations.length - 1].properties = {
          ...stations[stations.length - 1].properties,
          boarding_role: "alight"
        }
      }
    })
  }

  // Keep colocated 上客／下客 tips readable when TDX parks both on one point.
  intercityBoardingLatLng(feature, latlng, route) {
    if (route?.city_id !== "InterCity" || feature?.properties?.boarding_role !== "alight") return latlng
    if (!latlng || typeof latlng.lat !== "number") return latlng

    const L = window.L
    const meters = 18
    const lat = latlng.lat + (meters / 110540)
    const lng = latlng.lng + (meters / (111320 * Math.cos((latlng.lat * Math.PI) / 180)))
    return L.latLng(lat, lng)
  }

  clearTerminalStationRoles(stations) {
    stations.forEach((feature) => {
      if (feature.properties?.station_role) delete feature.properties.station_role
    })
  }

  cloneGeoJSONForRender(data) {
    return {
      ...data,
      features: (data.features || []).map((feature) => ({
        ...feature,
        properties: feature.properties ? { ...feature.properties } : feature.properties
      }))
    }
  }

  stationRefSortKey(ref) {
    const value = (ref || "").split(";")[0]
    const prefix = value.match(/^[A-Z]+/)?.[0] || ""
    const numeric = value.match(/\d+/)?.[0] || "0"
    const suffix = value.slice(prefix.length + numeric.length)
    const suffixRank = /^\d+[a-z]$/i.test(value) ? 0 : suffix ? 2 : 1

    return [ prefix, parseInt(numeric, 10), suffixRank, suffix ]
  }

  danhaiFeatureOnSegment(feature, segment) {
    if (feature.properties?.segment === segment) return true

    return feature.properties?.danhai_segments?.includes(segment) || false
  }

  sortDanhaiSegmentStations(stations, segment) {
    const sortKey = (ref) => {
      if (DANHAI_SHARED_STATION_REFS.has(ref)) return parseInt(ref.slice(1), 10)

      if (segment === "lanhai") {
        const lanhaiIndex = DANHAI_LANHAI_STATION_ORDER.indexOf(ref)
        if (lanhaiIndex >= 0) return 10 + lanhaiIndex
      }

      const match = ref.match(/V(\d+)/i)
      return match ? parseInt(match[1], 10) : 99
    }

    return stations.slice().sort((left, right) => {
      return sortKey(left.properties?.ref) - sortKey(right.properties?.ref)
    })
  }

  isTerminalStation(feature) {
    if (feature?.properties?.shared_junction) return false

    const role = feature?.properties?.station_role
    return role === "origin" || role === "destination"
  }

  terminalStationLabel(feature) {
    const role = feature?.properties?.station_role
    if (role === "origin") return this.t("terminal.origin")
    if (role === "destination") return this.t("terminal.destination")
    return null
  }

  geoJSONForMapRender(data, route) {
    let features = data.features || []

    if (route?.id === "airport_mrt_express") {
      features = features.filter((feature) => feature.properties?.feature_type !== "station")
    }

    if (this.isTraRoute(route?.id)) {
      features = this.filterTraSharedStationFeatures(features, route)
    }

    if (route?.city_id) {
      features = this.mergeBusSharedTerminals(features)
    }

    return { ...data, features }
  }

  // Termini (a direction's first/last stop, including loops that start and end
  // at the same pole) usually share one physical pole; draw a single marker.
  mergeBusSharedTerminals(features) {
    const byDirection = new Map()
    features.forEach((feature) => {
      if (feature.properties?.feature_type !== "station") return
      if (!Array.isArray(feature.geometry?.coordinates)) return
      const key = String(feature.properties?.direction ?? "")
      if (!byDirection.has(key)) byDirection.set(key, [])
      byDirection.get(key).push(feature)
    })

    const termini = []
    byDirection.forEach((stations) => {
      ;[ stations[0], stations[stations.length - 1] ].forEach((station) => {
        if (station && !termini.includes(station)) termini.push(station)
      })
    })

    const groups = []
    termini.forEach((station) => {
      const [ lng, lat ] = station.geometry.coordinates
      const group = groups.find((candidate) => candidate[0].properties?.name === station.properties?.name &&
        candidate[0].properties?.platform === station.properties?.platform &&
        candidate.some((member) => {
          const [ otherLng, otherLat ] = member.geometry.coordinates
          return this.lonLatDistanceMeters(lng, lat, otherLng, otherLat) <= 500
        }))
      if (group) group.push(station)
      else groups.push([ station ])
    })

    const dropped = new Set()
    const replacements = new Map()
    groups.forEach(([ kept, ...duplicates ]) => {
      if (duplicates.length === 0) return

      const members = [ kept, ...duplicates ]
      const lng = members.reduce((sum, member) => sum + member.geometry.coordinates[0], 0) / members.length
      const lat = members.reduce((sum, member) => sum + member.geometry.coordinates[1], 0) / members.length
      duplicates.forEach((duplicate) => dropped.add(duplicate))
      replacements.set(kept, { ...kept, geometry: { ...kept.geometry, coordinates: [ lng, lat ] } })
    })

    if (dropped.size === 0) return features
    return features
      .filter((feature) => !dropped.has(feature))
      .map((feature) => replacements.get(feature) || feature)
  }

  refreshTraSharedStationOwners() {
    this.traStationOwnerByRef = this.buildTraStationOwnerByRef()
  }

  buildTraStationOwnerByRef() {
    const owners = new Map()

    ;(this.routesManifest.tra || []).forEach((route) => {
      if (!this.isRouteLayerVisible(route.id)) return

      const file = route.file || route.url
      const data = file ? this.geoJSONDataByUrl[file] : null
      if (!data) return

      this.stationRefsFromGeoJSON(data).forEach((ref) => {
        const numericRef = this.traNumericStationRef(ref)
        if (!numericRef) return

        const current = owners.get(numericRef)
        const routePriority = this.traBranchJunctionPriority(route.id, numericRef)
        const currentPriority = current
          ? this.traBranchJunctionPriority(current, numericRef)
          : Number.POSITIVE_INFINITY

        if (!current || routePriority < currentPriority) {
          owners.set(numericRef, route.id)
        }
      })
    })

    return owners
  }

  stationRefsFromGeoJSON(data) {
    return (data.features || []).flatMap((feature) => {
      if (feature.properties?.feature_type !== "station") return []

      const ref = feature.properties?.ref
      return ref ? [ ref ] : []
    })
  }

  traRouteStationPriority(routeId) {
    if (!TRA_BRANCH_ROUTE_IDS.has(routeId)) return 0

    return TRA_BRANCH_ROUTE_PRIORITY[routeId] ?? 1
  }

  traBranchJunctionRefs(routeId) {
    return TRA_BRANCH_JUNCTION_REFS[routeId] || []
  }

  traMainLineJunctionRefs(routeId) {
    return TRA_MAIN_LINE_JUNCTION_REFS[routeId] || []
  }

  traLineOriginRefs(routeId) {
    return TRA_LINE_ORIGIN_REFS[routeId] || []
  }

  traLineFinishRefs(routeId) {
    return TRA_LINE_FINISH_REFS[routeId] || []
  }

  traBranchJunctionPriority(routeId, ref) {
    if (this.traBranchJunctionRefs(routeId).includes(ref)) return -1
    if (this.traLineOriginRefs(routeId).includes(ref)) return -1
    if (this.traLineFinishRefs(routeId).includes(ref)) return -1
    if (this.traMainLineJunctionRefs(routeId).includes(ref)) return 0

    return this.traRouteStationPriority(routeId)
  }

  traNumericStationRef(ref) {
    if (!ref) return null

    const primary = ref.toString().split(";")[0].trim()
    const junction = primary.match(/^(\d+)-[A-Z]+$/)
    if (junction) return junction[1]

    return /^\d+$/.test(primary) ? primary : null
  }

  filterTraSharedStationFeatures(features, route) {
    const owners = this.traStationOwnerByRef || new Map()

    return features.filter((feature) => {
      if (feature.properties?.feature_type !== "station") return true

      const ref = this.traNumericStationRef(feature.properties?.ref)
      if (!ref) return true

      if (feature.properties?.shared_junction) return true

      const owner = owners.get(ref)
      return !owner || owner === route.id
    })
  }

  async refreshTraSharedStationLayers(justLoadedId = null) {
    this.refreshTraSharedStationOwners()

    const routeIds = (this.routesManifest.tra || [])
      .map((route) => route.id)
      .filter((routeId) => {
        return routeId !== justLoadedId &&
          this.layerVisible[routeId] &&
          this.layerGroups[routeId]?.getLayers().length > 0
      })

    await Promise.all(routeIds.map((routeId) => this.reloadTraLayer(routeId)))
  }

  async reloadTraLayer(layerId) {
    const generation = this.bumpLayerGeneration(layerId)
    const group = this.layerGroups[layerId]
    if (!group) return

    group.clearLayers()
    await this.loadLayer(layerId, generation, { skipTraRefresh: true })
  }

  deduplicateDanhaiStationFeatures(features) {
    const stationsByRef = new Map()
    const output = []

    features.forEach((feature) => {
      if (feature.properties?.feature_type !== "station") {
        output.push(feature)
        return
      }

      const ref = feature.properties?.ref
      if (!ref || !DANHAI_SHARED_STATION_REFS.has(ref)) {
        output.push(feature)
        return
      }

      const existing = stationsByRef.get(ref)
      if (!existing) {
        const segments = feature.properties?.segment ? [ feature.properties.segment ] : []
        stationsByRef.set(ref, {
          ...feature,
          properties: {
            ...feature.properties,
            danhai_segments: segments
          }
        })
        return
      }

      const segments = existing.properties.danhai_segments || []
      const segment = feature.properties?.segment
      if (segment && !segments.includes(segment)) segments.push(segment)
      existing.properties.danhai_segments = segments

      const [ lng, lat ] = feature.geometry?.coordinates || []
      const [ existingLng, existingLat ] = existing.geometry?.coordinates || []
      if (lng == null || lat == null || existingLng == null || existingLat == null) return

      existing.geometry = {
        type: "Point",
        coordinates: [ (existingLng + lng) / 2, (existingLat + lat) / 2 ]
      }
    })

    return output.concat(Array.from(stationsByRef.values()))
  }

  danhaiLineLabel(feature) {
    const segments = feature.properties?.danhai_segments
    if (!segments || segments.length === 0) return feature.properties?.line

    const labels = segments.map((segment) => (
      segment === "lushan" ? this.t("sections.lushan") : this.t("sections.lanhai")
    ))

    return this.t("lines.danhai", { segments: labels.join(this.t("segment_sep")) })
  }

  skytrainLineLabel(feature) {
    const segment = feature.properties?.segment
    if (segment === "north") return this.t("lines.skytrain_north")
    if (segment === "south") return this.t("lines.skytrain_south")

    return feature.properties?.line
  }

  bringAirportMrtCommuterLinesToFront(group) {
    group.eachLayer((container) => {
      if (typeof container.eachLayer !== "function") return

      container.eachLayer((layer) => {
        const path = layer._path || layer.getElement?.()
        if (path?.classList?.contains("airport-mrt-commuter-line") && typeof layer.bringToFront === "function") {
          layer.bringToFront()
        }
      })
    })
  }

  isAirportMrtExpressStop(ref) {
    if (!ref) return false

    return this.transferStationRefs(ref).some((part) => AIRPORT_MRT_EXPRESS_STOP_REFS.has(part))
  }

  isAirportMrtExpressTransferStation(routeId, ref) {
    if (!this.isAirportMrtExpressStop(ref)) return false

    return routeId === "airport_mrt" || routeId === "airport_mrt_express"
  }

  routeDisplayColor(route) {
    if (!route) return null

    if (route.id === "airport_mrt") return AIRPORT_MRT_COMMUTER_COLOR
    if (route.id === "airport_mrt_express") return EXPRESS_LINE_COLOR
    if (DANHAI_LAYER_IDS.has(route.id)) return DANHAI_LRT_COLOR

    return route.color || null
  }

  addJointColorOverlay(geoLayer, route) {
    const color2 = route?.color_2
    if (!color2 || typeof geoLayer?.eachLayer !== "function") return

    const primary = this.routeDisplayColor(route) || route.color
    if (primary && String(primary).toLowerCase() === String(color2).toLowerCase()) return

    const L = window.L
    const partners = []
    geoLayer.eachLayer((layer) => {
      if (!this.isRouteLineFeature(layer.feature) || typeof layer.getLatLngs !== "function") return
      if (layer.options?.paleOutline) return

      const style = this.styleForFeature(layer.feature, color2, route, { forceColor: color2, joint: true })
      const partner = L.polyline(layer.getLatLngs(), { ...style, interactive: false })
      partner.feature = layer.feature
      partner.options.jointColor = true
      partners.push(partner)
    })
    partners.forEach((partner) => geoLayer.addLayer(partner))
  }

  // Dark underlay for pale / frequency-washed strokes. CSS filter only works on
  // SVG paths; production uses Canvas, so sparse lines (橘12 / 橘22) need a real stroke.
  addPaleStrokeOutline(geoLayer, route, color) {
    if (typeof geoLayer?.eachLayer !== "function") return

    const L = window.L
    const lines = []
    geoLayer.eachLayer((layer) => {
      if (layer.options?.paleOutline || layer.options?.jointColor) return
      if (!this.isRouteLineFeature(layer.feature) && layer.feature?.properties?.feature_type !== "depot_spur") return
      if (typeof layer.getLatLngs !== "function") return
      lines.push(layer)
    })

    const emphasisId = this.emphasizedRouteId()
    const dimmed = Boolean(emphasisId && route?.id && route.id !== emphasisId)

    lines.forEach((layer) => {
      const style = this.styleForFeature(layer.feature, color, route)
      if (!style?.color || !this.strokeNeedsPaleOutline(style.color, route)) return

      // Always add the underlay so emphasis toggles can show/hide it; keep it
      // invisible while dimmed (translucent ink cannot cover a dark rim).
      const outlineStyle = dimmed
        ? { ...this.paleOutlineStyle(style), opacity: 0, weight: 0 }
        : this.paleOutlineStyle(style)
      const outline = L.polyline(layer.getLatLngs(), outlineStyle)
      outline.feature = layer.feature
      outline.options.paleOutline = true
      // Underlay sibling: outline is a newer stamp, so callers must restack after
      // the FeatureGroup is on the map (see restackPaleStrokeOutlines).
      geoLayer.removeLayer(layer)
      geoLayer.addLayer(outline)
      geoLayer.addLayer(layer)
    })
  }

  // Leaflet FeatureGroup iterates integer stamps ascending. Pale outlines are
  // created after the stroke, so onAdd / bringToFront would paint them on top
  // and fully hide the washed colour. Draw underlays first, ink last.
  restackPaleStrokeOutlines(root) {
    if (!root) return

    const outlines = []
    const strokes = []
    const visit = (layer) => {
      if (!layer) return
      if (typeof layer.eachLayer === "function" && typeof layer.getLatLngs !== "function") {
        layer.eachLayer((child) => visit(child))
        return
      }
      if (typeof layer.getLatLngs !== "function") return
      if (layer.options?.paleOutline) outlines.push(layer)
      else strokes.push(layer)
    }

    visit(root)
    if (!outlines.length) return

    outlines.forEach((layer) => {
      if (typeof layer.bringToFront === "function") layer.bringToFront()
    })
    strokes.forEach((layer) => {
      if (typeof layer.bringToFront === "function") layer.bringToFront()
    })
  }

  paleOutlineStyle(lineStyle) {
    return {
      color: BUS_PALE_OUTLINE_COLOR,
      weight: (lineStyle.weight || 3) + BUS_PALE_OUTLINE_EXTRA_WEIGHT,
      // Rim only — the coloured stroke sits opaque on top, so keep this modest.
      opacity: BUS_PALE_OUTLINE_OPACITY,
      interactive: false,
      lineCap: lineStyle.lineCap || "round",
      lineJoin: lineStyle.lineJoin || "round",
      className: "route-line--pale-outline",
      pane: lineStyle.pane
    }
  }

  styleForFeature(feature, color, route = null, options = null) {
    if (feature.geometry?.type !== "LineString" && feature.geometry?.type !== "MultiLineString") {
      return {}
    }

    const isExpress = feature.properties?.feature_type === "express_route" ||
      feature.properties?.service_type === "express" ||
      route?.id === "airport_mrt_express"
    const emphasisId = this.emphasizedRouteId()
    const dimmed = Boolean(emphasisId && route?.id && route.id !== emphasisId)
    const haloBoost = this.routeStrokeBoost()
    const dimFactor = dimmed ? 0.28 : 1

    if (isExpress) {
      return {
        pane: this.expressRoutePane,
        className: this.routeLineClassNames({
          base: "airport-mrt-express-line",
          color: EXPRESS_LINE_COLOR,
          halo: haloBoost,
          dimmed
        }),
        color: EXPRESS_LINE_COLOR,
        weight: 6 + haloBoost,
        opacity: 1 * dimFactor,
        lineCap: "round",
        lineJoin: "round"
      }
    }

    if (route?.id === "airport_mrt") {
      return {
        pane: this.commuterRoutePane,
        className: this.routeLineClassNames({
          base: "airport-mrt-commuter-line",
          color: AIRPORT_MRT_COMMUTER_COLOR,
          halo: haloBoost,
          dimmed
        }),
        color: AIRPORT_MRT_COMMUTER_COLOR,
        weight: 6 + haloBoost,
        opacity: 0.95 * dimFactor,
        lineCap: "round",
        lineJoin: "round"
      }
    }

    if (DANHAI_LAYER_IDS.has(route?.id)) {
      return {
        className: this.routeLineClassNames({ color: DANHAI_LRT_COLOR, halo: haloBoost, dimmed }),
        color: DANHAI_LRT_COLOR,
        weight: 6 + haloBoost,
        opacity: 0.95 * dimFactor,
        lineCap: "round",
        lineJoin: "round"
      }
    }

    if (feature.properties?.feature_type === "depot_spur") {
      const spurColor = feature.properties?.color || this.routeDisplayColor(route) || color
      return {
        className: this.routeLineClassNames({
          base: "depot-spur-line",
          color: spurColor,
          halo: haloBoost,
          dimmed
        }),
        color: spurColor,
        weight: 4 + Math.min(haloBoost, 1),
        opacity: 0.85 * dimFactor,
        lineCap: "round",
        lineJoin: "round"
      }
    }

    const baseColor = options?.forceColor || feature.properties?.color || this.routeDisplayColor(route) || color
    const strokeColor = this.frequencyShadedColor(baseColor, route)
    const emphasized = route?.id === emphasisId
    const jointOverlay = Boolean(options?.joint)
    const dualRoute = Boolean(route?.color_2)
    // Frequency wash stays on the stroke even when selected — emphasis is
    // weight/halo only. Otherwise arrows + sidebar swatches look pale while
    // the polyline snaps back to full operator ink.
    // Dual-colour routes keep ink more opaque so colour_2 dashes read as a
    // second solid stripe instead of muddy transparency over colour_1.
    let opacity = this.frequencyLineOpacity(route, dimFactor)
    if (emphasized) opacity = Math.max(0.85, this.frequencyLineOpacity(route, 1)) * dimFactor
    if (dualRoute) opacity = Math.max(opacity, 0.9 * dimFactor)
    if (jointOverlay) opacity = Math.min(1, Math.max(0.95, opacity))
    // Pale underlay only reads as a rim when the washed stroke is opaque;
    // otherwise the dark casing shows through the whole line. Skip while
    // dimmed — alpha fade would let the rim muddy the colour again.
    if (!jointOverlay && !dimmed && this.strokeNeedsPaleOutline(strokeColor, route)) {
      opacity = Math.min(1, Math.max(opacity, 0.98))
    }

    return {
      className: this.routeLineClassNames({
        color: strokeColor,
        route,
        halo: haloBoost,
        dimmed,
        joint: jointOverlay
      }),
      color: strokeColor,
      weight: (emphasized ? 6 : this.frequencyLineWeight(route)) + haloBoost,
      opacity,
      dashArray: jointOverlay ? BUS_JOINT_DASH : null,
      lineCap: jointOverlay ? "butt" : "round",
      lineJoin: "round"
    }
  }

  // Pale / washed ink gets a darkest edge so yellow and frequency-faded lines
  // stay readable on the light basemap.
  routeLineClassNames({ base = "", color = null, route = null, halo = false, dimmed = false, joint = false } = {}) {
    return [
      base,
      halo ? "route-line--halo" : "",
      dimmed ? "route-line--dimmed" : "",
      joint ? "route-line--joint" : "",
      this.strokeNeedsPaleOutline(color, route) ? "route-line--pale" : ""
    ].filter(Boolean).join(" ")
  }

  strokeIsPale(color) {
    const rgb = this.parseHexRgb(color)
    if (!rgb) return false

    const [ r, g, b ] = rgb.map((value) => value / 255)
    // Perceived brightness. Gate sits above metro orange (#F8B61C ≈ 0.76) so
    // 中和新蘆線 keeps a solid stroke; yellow / lime (環狀 #FEDB00、小碧潭
    // #CEDC00) and cream bus washes still get a dark rim.
    const brightness = Math.sqrt((0.241 * r * r) + (0.691 * g * g) + (0.068 * b * b))
    return brightness >= 0.78
  }

  // Bright washed ink, or sparse frequency tier (橘22-class 淺 lines).
  strokeNeedsPaleOutline(color, route = null) {
    if (this.strokeIsPale(color)) return true
    return this.frequencyWashFade(route) >= BUS_PALE_OUTLINE_MIN_FADE
  }

  frequencyWashFade(route) {
    const level = this.frequencyLevel(route)
    if (level == null) return 0

    return Math.round((1 - level) * BUS_FREQUENCY_MAX_FADE * 20) / 20
  }

  parseHexRgb(color) {
    const match = String(color || "").trim().match(/^#([0-9a-f]{3}|[0-9a-f]{6})$/i)
    if (!match) return null

    const digits = match[1].length === 3 ? match[1].replace(/./g, (digit) => digit + digit) : match[1]
    return [ 0, 2, 4 ].map((offset) => parseInt(digits.slice(offset, offset + 2), 16))
  }

  // Prefer 例假日 trip counts when today is a day off; else weekday daily_trips.
  frequencyTrips(route) {
    if (this.busFrequencyHolidayValue) {
      const holiday = Number(route.holiday_trips)
      if (holiday > 0) return holiday
    }

    const weekday = Number(route.daily_trips)
    return weekday > 0 ? weekday : NaN
  }

  // 0 = 班次少／淺, 1 = 班次多／實. Null for rail (not shaded by trip counts).
  frequencyLevel(route) {
    if (!route?.city_id) return null

    const trips = this.frequencyTrips(route)
    // Unknown trip counts stay mid-pale so they do not read as trunks.
    if (!(trips > 0)) return 0.35

    return Math.min(1, Math.max(0,
      Math.log(trips / BUS_FREQUENCY_FAINT_TRIPS) / Math.log(BUS_FREQUENCY_FULL_TRIPS / BUS_FREQUENCY_FAINT_TRIPS)
    ))
  }

  frequencyLineWeight(route) {
    const level = this.frequencyLevel(route)
    if (level == null) return 5

    // Thin when sparse, thicker when frequent (3px → 6px).
    return 3 + (level * 3)
  }

  frequencyLineOpacity(route, dimFactor = 1) {
    const level = this.frequencyLevel(route)
    if (level == null) return 0.9 * dimFactor

    // Sparse lines also drop opacity so "淺" reads on busy corridors,
    // but keep a readable floor (was 0.45 — too faint for 4-trip routes).
    return (0.6 + (level * 0.35)) * dimFactor
  }

  // 班次少 → fade toward the basemap (淺); 班次多 → keep operator colour (實).
  frequencyShadedColor(color, route) {
    if (!route?.city_id || typeof color !== "string") return color

    const fade = this.frequencyWashFade(route)
    if (fade <= 0) return color

    const dark = document.documentElement.classList.contains("dark") || this.basemapStyle === "sat"
    const wash = dark ? "#111827" : "#ffffff"
    const key = `${color}|${fade}|${wash}`
    this.frequencyColorCache ||= new Map()
    if (!this.frequencyColorCache.has(key)) {
      this.frequencyColorCache.set(key, this.mixHexColors(color, wash, fade))
    }
    return this.frequencyColorCache.get(key)
  }

  paintFrequencySwatch(element, color, route) {
    if (!element) return

    const second = route?.color_2 || ""
    element.dataset.frequencySwatch = "1"
    element.dataset.frequencyColor = color || ""
    if (second) element.dataset.frequencyColor2 = second
    else delete element.dataset.frequencyColor2
    if (route?.city_id) {
      element.dataset.frequencyCity = route.city_id
      if (route.daily_trips != null && route.daily_trips !== "") {
        element.dataset.frequencyWeekdayTrips = String(route.daily_trips)
      }
      if (route.holiday_trips != null && route.holiday_trips !== "") {
        element.dataset.frequencyHolidayTrips = String(route.holiday_trips)
      }
      const trips = this.frequencyTrips(route)
      if (trips > 0) element.dataset.frequencyTrips = String(trips)
      else delete element.dataset.frequencyTrips
    }
    this.applySwatchColors(element, color, second, route)
  }

  applySwatchColors(element, color, second, route) {
    const shaded = this.frequencyShadedColor(color, route)
    const shaded2 = second ? this.frequencyShadedColor(second, route) : ""
    if (shaded2) {
      element.style.backgroundColor = ""
      element.style.backgroundImage = `linear-gradient(90deg, ${shaded} 50%, ${shaded2} 50%)`
    } else {
      element.style.backgroundImage = ""
      element.style.backgroundColor = shaded
    }
  }

  refreshFrequencySwatches() {
    this.element.querySelectorAll("[data-frequency-swatch]").forEach((element) => {
      const color = element.dataset.frequencyColor
      if (!color) return

      const route = element.dataset.frequencyCity
        ? {
          city_id: element.dataset.frequencyCity,
          daily_trips: element.dataset.frequencyWeekdayTrips || element.dataset.frequencyTrips,
          holiday_trips: element.dataset.frequencyHolidayTrips,
          color_2: element.dataset.frequencyColor2
        }
        : { color_2: element.dataset.frequencyColor2 }
      this.applySwatchColors(element, color, element.dataset.frequencyColor2, route)
    })
  }

  mixHexColors(color, toward, amount) {
    const from = this.parseHexRgb(color)
    const to = this.parseHexRgb(toward)
    if (!from || !to) return color

    return `#${from.map((value, index) => Math.round(value + (to[index] - value) * amount).toString(16).padStart(2, "0")).join("")}`
  }

  // Only an explicit selection dims the other lines; routes still streaming in
  // must not be dimmed against whichever one happened to finish first.
  emphasizedRouteId() {
    const id = this.selectedRouteId
    return id && this.layerVisible?.[id] ? id : null
  }

  routeStrokeBoost() {
    const dark = document.documentElement.classList.contains("dark")
    if (this.basemapStyle === "sat") return 2
    if (dark) return 1
    return 0
  }

  applyRouteEmphasis() {
    if (!this.map || !this.layerGroups) return

    this.visibleRouteLayerIds().forEach((layerId) => {
      const route = this.findRoute(layerId)
      const group = this.layerGroups[layerId]
      if (!group || !route) return

      const color = this.routeDisplayColor(route) || LAYER_COLORS[layerId] || "#666666"
      const stopColor = this.frequencyShadedColor(color, route)
      const emphasisId = this.emphasizedRouteId()
      const dimmed = Boolean(emphasisId && route.id !== emphasisId)

      group.eachLayer((geoLayer) => {
        if (typeof geoLayer.eachLayer !== "function") return

        geoLayer.eachLayer((layer) => {
          if (!layer.feature || typeof layer.setStyle !== "function") return

          const featureType = layer.feature.properties?.feature_type
          // Bus stop dots share the frequency wash; leave rail markers alone
          // (they keep per-line / transfer colours from first paint).
          if (route.city_id && featureType === "station") {
            const jointColors = this.jointBusStopColors(route, color)
            if (jointColors && layer.options?.jointStop && typeof layer.setIcon === "function") {
              layer.setIcon(this.jointBusStopIcon(jointColors.map((ink) => this.frequencyShadedColor(ink, route))))
              return
            }
            if (layer.options?.fillColor != null) {
              layer.setStyle({ fillColor: stopColor })
              return
            }
          }

          if (!this.isRouteLineFeature(layer.feature) && featureType !== "depot_spur") return

          const joint = layer.options?.jointColor
          const lineColor = joint ? route.color_2 : color
          if (!lineColor) return

          const lineStyle = this.styleForFeature(
            layer.feature,
            lineColor,
            route,
            joint ? { forceColor: lineColor, joint: true } : null
          )

          if (layer.options?.paleOutline) {
            if (!dimmed && lineStyle?.color && this.strokeNeedsPaleOutline(lineStyle.color, route)) {
              layer.setStyle(this.paleOutlineStyle(lineStyle))
            } else {
              layer.setStyle({ opacity: 0, weight: 0 })
            }
            return
          }

          layer.setStyle(lineStyle)
        })
      })
    })

    this.restackBusCampusLayers()
    this.scheduleBusArrowRefresh()
  }

  stationColorForRoute(routeId, feature, stationRef, fallbackColor) {
    if (routeId === "airport_mrt") return AIRPORT_MRT_COMMUTER_COLOR
    if (routeId === "airport_mrt_express") {
      return feature.properties?.express_service ? EXPRESS_LINE_COLOR : AIRPORT_MRT_COMMUTER_COLOR
    }
    if (DANHAI_LAYER_IDS.has(routeId) || routeId === DANHAI_SCHEDULE_ROUTE_ID) return DANHAI_LRT_COLOR

    return feature.properties?.color || this.colorForStationRef(stationRef) || fallbackColor
  }

  visibleRouteLayerIds() {
    return this.visibleRouteState().layerIds.slice()
  }

  loadedLinePrefixes() {
    return this.visibleRouteLayerIds()
      .map((layerId) => this.findRoute(layerId)?.ref)
      .filter(Boolean)
  }

  cacheRouteTracks(routeId, data) {
    this.routeTracksByRouteId[routeId] = this.extractRouteTracks(data, { includeDepot: true })
    // Vehicle motion must follow the passenger main line, never depot spurs.
    this.vehicleTracksByRouteId[routeId] = this.extractRouteTracks(data, { includeDepot: false })
    delete this.routeChainage[routeId]
    delete this.hopChainage[routeId]
    this.stationKmCache?.clear()

    // Timetable vehicles still use danhai_lrt; merge segment tracks under that id.
    if (DANHAI_LAYER_IDS.has(routeId)) this.mergeDanhaiScheduleTracks()
  }

  mergeDanhaiScheduleTracks() {
    const tracks = []
    DANHAI_LAYER_IDS.forEach((layerId) => {
      const lines = this.vehicleTracksByRouteId[layerId]
      if (lines?.length) tracks.push(...lines)
    })
    if (tracks.length === 0) {
      delete this.vehicleTracksByRouteId[DANHAI_SCHEDULE_ROUTE_ID]
      delete this.routeTracksByRouteId[DANHAI_SCHEDULE_ROUTE_ID]
      return
    }

    this.vehicleTracksByRouteId[DANHAI_SCHEDULE_ROUTE_ID] = tracks
    const withDepot = []
    DANHAI_LAYER_IDS.forEach((layerId) => {
      const lines = this.routeTracksByRouteId[layerId]
      if (lines?.length) withDepot.push(...lines)
    })
    this.routeTracksByRouteId[DANHAI_SCHEDULE_ROUTE_ID] = withDepot
    delete this.routeChainage[DANHAI_SCHEDULE_ROUTE_ID]
    delete this.hopChainage[DANHAI_SCHEDULE_ROUTE_ID]
  }

  extractRouteTracks(data, { includeDepot = true } = {}) {
    const lines = []

    ;(data.features || []).forEach((feature) => {
      const featureType = feature.properties?.feature_type
      const allowed =
        featureType === "route" ||
        featureType === "express_route" ||
        (includeDepot && featureType === "depot_spur")
      if (!allowed) return

      const geometry = feature.geometry
      if (geometry?.type === "LineString") {
        lines.push(geometry.coordinates)
      } else if (geometry?.type === "MultiLineString") {
        geometry.coordinates.forEach((coordinates) => lines.push(coordinates))
      }
    })

    return lines
  }

  vehicleTracksFor(routeId) {
    return this.vehicleTracksByRouteId[routeId] || this.routeTracksByRouteId[routeId] || []
  }

  routeUsesParallelTracks(route) {
    if (!PARALLEL_TRACK_ROUTE_IDS.has(route?.id)) return false

    // Zoomed out: keep a single corridor so geographic offsets do not fan into scallops.
    const zoom = this.map?.getZoom() ?? 12
    return zoom >= PARALLEL_TRACK_MIN_ZOOM
  }

  scheduleParallelTracksRefresh() {
    if (!this.map) return

    const zoom = this.map.getZoom() ?? 12
    const parallelActive = zoom >= PARALLEL_TRACK_MIN_ZOOM
    const busBandsActive = zoom >= BUS_BAND_MIN_ZOOM
    // Rebuild whenever zoom changes enough that screen-fixed meter offsets drift.
    const zoomKey = this.parallelOffsetZoomKeyFor(zoom)
    const modeChanged =
      this.parallelTracksActive !== parallelActive ||
      this.busBandsActive !== busBandsActive
    const zoomKeyChanged = this.parallelOffsetZoomKey !== zoomKey
    if (!modeChanged && !zoomKeyChanged) return

    this.parallelTracksActive = parallelActive
    this.busBandsActive = busBandsActive
    this.parallelOffsetZoomKey = zoomKey
    this.invalidateBusBandPeerCache()

    if (this.parallelTracksRefreshTimer) clearTimeout(this.parallelTracksRefreshTimer)

    // Mode toggles need a quick rebuild; pixel-gap drift can wait and coalesce.
    const delay = modeChanged ? 80 : 350
    this.parallelTracksRefreshTimer = setTimeout(() => {
      this.parallelTracksRefreshTimer = null
      this.refreshVisibleParallelLayers({ modeChanged })
    }, delay)
  }

  parallelOffsetZoomKeyFor(zoom) {
    return Math.round((Number(zoom) || 12) * 4) / 4
  }

  // Convert a constant on-screen gap into meters at the current zoom/lat.
  screenGapMeters(pixels) {
    const map = this.map
    const L = window.L
    const px = Math.abs(Number(pixels) || 0)
    if (!map || !L || px === 0) return px

    const center = map.getCenter()
    const origin = map.latLngToContainerPoint(center)
    const shifted = map.containerPointToLatLng(L.point(origin.x + px, origin.y))
    const meters = map.distance(center, shifted)
    if (!Number.isFinite(meters) || meters <= 0) return px * 2
    return meters
  }

  async refreshVisibleParallelLayers({ modeChanged = true } = {}) {
    if (!this.mapReady || !this.map) return

    const busBandsActive = this.busBandsActive
    const layerIds = this.visibleRouteLayerIds().filter((layerId) => {
      return this.routesToLoad(layerId).some((route) => {
        if (PARALLEL_TRACK_ROUTE_IDS.has(route?.id)) return true
        if (this.routeUsesBusBands(route)) return true
        // Direction-split city buses: rebuild when band mode flips, or while bands
        // are on so screen-fixed gaps stay correct. Never rebuild every bus on
        // unrelated zoom ticks below BUS_BAND_MIN_ZOOM.
        if (route?.city_id) return modeChanged || busBandsActive
        return false
      })
    })
    if (layerIds.length === 0) return
    await this.rebuildRouteLayers(layerIds)
  }

  async rebuildRouteLayers(layerIds) {
    if (layerIds.some((layerId) => this.findRoute(layerId)?.city_id)) this.busArrowGroup?.clearLayers()

    await this.mapPool(layerIds, LAYER_LOAD_CONCURRENCY, async (layerId) => {
      const generation = this.bumpLayerGeneration(layerId)
      const group = this.layerGroups[layerId]
      if (!group) return

      this.clearStationLabelsForLayer(layerId)
      group.clearLayers()

      try {
        await this.loadLayer(layerId, generation)
      } catch (error) {
        console.warn("Failed to rebuild layer", layerId, error)
        return
      }

      if (!this.isLayerGenerationCurrent(layerId, generation) || !this.layerVisible[layerId]) return

      if (group.getLayers().length > 0) {
        if (!this.map.hasLayer(group)) group.addTo(this.map)
        if (layerId === "airport_mrt") this.bringAirportMrtCommuterLinesToFront(group)
      }
    })

    this.reindexVisibleStationCoordinates()
    this.updateOutOfStationTransfers()
    this.updateMetroDepots()
    this.updateBusDepots()
    this.applyRouteEmphasis()
    this.refreshStationLabels()
    this.scheduleBusArrowRefresh()
  }

  parallelHalfOffsetMeters(_data) {
    return this.screenGapMeters(PARALLEL_TRACK_HALF_GAP_PX)
  }

  referenceRouteLine(route, data) {
    if (route.id === "airport_mrt_express") {
      const mainRoute = this.findRoute("airport_mrt")
      const mainFile = mainRoute?.file || mainRoute?.url
      const mainData = mainFile ? this.geoJSONDataByUrl[mainFile] : null

      if (mainData) {
        const mainLine = this.routeLineCoordinates(mainData)
        if (mainLine.length >= 2) return mainLine
      }
    }

    return this.routeLineCoordinates(data)
  }

  routeLineForSegment(data, segment) {
    for (const feature of data.features || []) {
      if (feature.properties?.feature_type !== "route") continue
      if (feature.properties?.segment !== segment) continue

      const coordinates = feature.geometry?.coordinates
      if (feature.geometry?.type === "LineString" && coordinates?.length >= 2) return coordinates
    }

    return []
  }

  danhaiRouteLineForSegment(data, segment) {
    return this.routeLineForSegment(data, segment)
  }

  parallelOffsetMetersForFeature(route, feature, halfOffset) {
    const featureType = feature.properties?.feature_type
    if (featureType !== "route" && featureType !== "station") return null

    if (route.id === "airport_mrt") return -halfOffset
    if (route.id === "airport_mrt_express") return halfOffset

    if (route.id === "danhai_lushan") return -halfOffset
    if (route.id === "danhai_lanhai") return halfOffset

    if (route.id === "taoyuan_airport_skytrain") {
      const segment = feature.properties?.segment
      if (segment === "north") return -halfOffset
      if (segment === "south") return halfOffset
    }

    return null
  }

  bearingLineForFeature(route, feature, data, referenceLine) {
    if (route.id === "airport_mrt" || route.id === "airport_mrt_express") {
      return referenceLine.length >= 2 ? referenceLine : this.coordinatesFromFeature(feature)
    }

    if (feature.properties?.segment) {
      const segmentLine = this.routeLineForSegment(data, feature.properties.segment)
      if (segmentLine.length >= 2) return segmentLine
    }

    return this.coordinatesFromFeature(feature) || referenceLine
  }

  coordinatesFromFeature(feature) {
    const coordinates = feature.geometry?.coordinates
    if (feature.geometry?.type === "LineString" && coordinates?.length >= 2) return coordinates

    return []
  }

  // Several passes per refresh (layer rebuild, station reindex, transfers, bus
  // arrows) ask for the same offset geometry; keep the latest result per route.
  displayGeoJSON(data, route) {
    if (!data || !route?.id || PARALLEL_TRACK_ROUTE_IDS.has(route.id)) return this.computeDisplayGeoJSON(data, route)

    const bands = this.routeUsesBusDirectionBands(route)
      ? `${this.busBandOffsetMeters(route)}:${this.screenGapMeters(BUS_DIRECTION_HALF_GAP_PX)}`
      : "plain"
    const key = `${bands}:${this.busDirectionFilterFor(route) ?? "both"}`
    this.displayGeoJSONCache ||= new WeakMap()
    let byRoute = this.displayGeoJSONCache.get(data)
    if (!byRoute) {
      byRoute = new Map()
      this.displayGeoJSONCache.set(data, byRoute)
    }
    const cached = byRoute.get(route.id)
    if (cached?.key === key) return cached.result

    const result = this.computeDisplayGeoJSON(data, route)
    byRoute.set(route.id, { key, result })
    return result
  }

  computeDisplayGeoJSON(data, route) {
    let result = data
    const onlyDirection = this.busDirectionFilterFor(route)
    if (onlyDirection != null) {
      result = {
        ...result,
        features: (result.features || []).filter((feature) => {
          const direction = feature.properties?.direction
          return direction == null || direction === "" || Number(direction) === onlyDirection
        })
      }
    }

    if (route && this.routeUsesParallelTracks(route)) {
      const referenceLine = this.referenceRouteLine(route, data)
      const halfOffset = this.parallelHalfOffsetMeters(data)

      result = {
        ...result,
        features: (result.features || []).map((feature) => {
          const offset = this.parallelOffsetMetersForFeature(route, feature, halfOffset)
          if (!offset) return feature

          const bearingLine = this.bearingLineForFeature(route, feature, data, referenceLine)

          return this.offsetFeatureCoordinates(feature, offset, bearingLine)
        })
      }
    }

    if (!this.routeUsesBusDirectionBands(route)) return result

    const bandOffset = this.busBandOffsetMeters(route)
    const originals = result.features || []
    const offsetFeatures = originals.map((feature) => {
      const type = feature.properties?.feature_type
      if (type !== "route" && type !== "station") return feature

      // A lone direction stays on the street centreline.
      const offset = this.clampBusOffset(bandOffset + (onlyDirection == null ? this.busDirectionOffsetMeters(feature) : 0))
      if (!offset) return feature

      const bearingLine = type === "route"
        ? this.coordinatesFromFeature(feature)
        : this.busBearingLineForStop(data, feature)

      return this.offsetFeatureCoordinates(feature, offset, bearingLine)
    })

    return { ...result, features: this.bridgeBusDirectionHandoffs(originals, offsetFeatures) }
  }

  // When one direction simply continues into the other (the route runs on past
  // the terminus instead of turning back), the two direction bands sit on
  // opposite sides and leave a sideways gap; cross over with a short diagonal.
  bridgeBusDirectionHandoffs(originals, offsetFeatures) {
    const routeIndex = (direction) => originals.findIndex((feature) =>
      feature.properties?.feature_type === "route" &&
      feature.geometry?.type === "LineString" &&
      String(feature.properties?.direction) === direction)
    const indexes = [ routeIndex("0"), routeIndex("1") ]
    if (indexes.some((index) => index < 0)) return offsetFeatures

    const distance = ([ lng1, lat1 ], [ lng2, lat2 ]) => this.lonLatDistanceMeters(lng1, lat1, lng2, lat2)
    const bridged = [ ...offsetFeatures ]
    ;[ [ indexes[0], indexes[1] ], [ indexes[1], indexes[0] ] ].forEach(([ arrivingIndex, departingIndex ]) => {
      const original = originals[arrivingIndex].geometry.coordinates
      const next = originals[departingIndex].geometry.coordinates
      if (distance(original[original.length - 1], next[0]) > 5) {
        if (!this.lineStartPassesNear(next, original[original.length - 1], 5, 60)) return
        if (original.length < 2 || next.length < 2) return
        const heading = ([ x1, y1 ], [ x2, y2 ]) => Math.atan2(y2 - y1, (x2 - x1) * Math.cos(y1 * Math.PI / 180))
        const turn = Math.abs(heading(original[original.length - 2], original[original.length - 1]) - heading(next[0], next[1]))
        if (Math.min(turn, 2 * Math.PI - turn) > Math.PI / 3) return
      }

      const arriving = bridged[arrivingIndex].geometry?.coordinates
      const departing = offsetFeatures[departingIndex].geometry?.coordinates
      if (!arriving?.length || !departing?.length) return

      const target = departing[0]
      const gap = distance(arriving[arriving.length - 1], target)
      if (gap < 1) return

      const taper = Math.max(gap * 3, 20)
      const kept = [ ...arriving ]
      while (kept.length > 2 && distance(kept[kept.length - 2], target) < taper) kept.pop()
      kept[kept.length - 1] = target

      const feature = bridged[arrivingIndex]
      bridged[arrivingIndex] = { ...feature, geometry: { ...feature.geometry, coordinates: kept } }
    })
    return bridged
  }

  // The departing line may start a little before the arriving line's end
  // (both overlap at the terminus), so test its opening stretch, not just its first vertex.
  lineStartPassesNear(coordinates, point, toleranceMeters, spanMeters) {
    const [ lng, lat ] = point
    let travelled = 0
    for (let index = 0; index < coordinates.length - 1 && travelled <= spanMeters; index += 1) {
      const start = coordinates[index]
      const finish = coordinates[index + 1]
      const { projectedX, projectedY } = this.projectLonLatOnSegment(lng, lat, start, finish)
      if (this.lonLatDistanceMeters(lng, lat, projectedX, projectedY) <= toleranceMeters) return true
      travelled += this.lonLatDistanceMeters(start[0], start[1], finish[0], finish[1])
    }
    return coordinates.length === 1 &&
      this.lonLatDistanceMeters(lng, lat, coordinates[0][0], coordinates[0][1]) <= toleranceMeters
  }

  routeUsesBusDirectionBands(route) {
    return Boolean(route?.city_id) && (this.map?.getZoom() ?? 12) >= BUS_BAND_MIN_ZOOM
  }

  clampBusOffset(meters) {
    if (!Number.isFinite(meters)) return 0
    return Math.max(-BUS_OFFSET_MAX_METERS, Math.min(BUS_OFFSET_MAX_METERS, meters))
  }

  busDirectionOffsetMeters(feature) {
    const half = this.screenGapMeters(BUS_DIRECTION_HALF_GAP_PX)
    const direction = feature?.properties?.direction
    if (direction === 0 || direction === "0") return -half
    if (direction === 1 || direction === "1") return half
    return 0
  }

  busBearingLineForStop(data, feature) {
    const direction = feature?.properties?.direction
    for (const candidate of data?.features || []) {
      if (candidate.properties?.feature_type !== "route") continue
      if (direction != null && candidate.properties?.direction != null &&
        String(candidate.properties.direction) !== String(direction)) continue

      const coordinates = this.coordinatesFromFeature(candidate)
      if (coordinates.length >= 2) return coordinates
    }

    return []
  }

  routeUsesBusBands(route) {
    // Side-by-side offset for any visible city bus that shares corridor with peers.
    return Boolean(route?.city_id)
  }

  visibleBusBandRoutes() {
    return this.visibleRouteState().busBandRoutes.slice()
  }

  // Kept for any older call sites / readability.
  visibleKeelungBusRoutes() {
    return this.visibleBusBandRoutes().filter((route) => route.city_id === "Keelung")
  }

  invalidateBusBandPeerCache() {
    this.busBandPeerCache = null
  }

  scheduleBusOverlapRefresh() {
    this.invalidateBusBandPeerCache()
    if ((this.map?.getZoom() ?? 12) < BUS_BAND_MIN_ZOOM) return
    if (this.visibleBusBandRoutes().length > BUS_OVERLAP_PEER_LIMIT) return

    if (this.busOverlapRefreshTimer) clearTimeout(this.busOverlapRefreshTimer)
    this.busOverlapRefreshTimer = setTimeout(() => {
      this.busOverlapRefreshTimer = null
      if (this.visibleBusBandRoutes().length > BUS_OVERLAP_PEER_LIMIT) return
      // Force rebuild so newly visible peers get side-by-side offsets.
      this.refreshVisibleParallelLayers({ modeChanged: true })
    }, 140)
  }

  busBandOffsetMeters(route) {
    if (!this.routeUsesBusBands(route)) return 0
    if ((this.map?.getZoom() ?? 12) < BUS_BAND_MIN_ZOOM) return 0

    const peers = this.busBandPeersFor(route)
    if (peers.length < 2) return 0

    const index = peers.findIndex((entry) => entry.id === route.id)
    if (index < 0) return 0

    const spacing = this.screenGapMeters(BUS_BAND_GAP_PX)
    return (index - ((peers.length - 1) / 2)) * spacing
  }

  busBandPeersFor(route) {
    const cache = this.ensureBusBandPeerCache()
    return cache.peersById[route.id] || [ route ]
  }

  ensureBusBandPeerCache() {
    const state = this.visibleRouteState()
    const routes = state.busBandRoutes
    const zoomKey = this.parallelOffsetZoomKeyFor(this.map?.getZoom() ?? 12)
    if (this.busBandPeerCache?.state === state && this.busBandPeerCache.zoomKey === zoomKey) return this.busBandPeerCache

    // Too many visible buses: skip O(n^2) corridor peer graph (prevents freezes).
    if (routes.length > BUS_OVERLAP_PEER_LIMIT) {
      this.busBandPeerCache = {
        state,
        zoomKey,
        peersById: Object.fromEntries(routes.map((route) => [ route.id, [ route ] ]))
      }
      return this.busBandPeerCache
    }

    this.busBandPeerCache = {
      state,
      zoomKey,
      peersById: this.buildBusBandPeerMap(routes)
    }
    return this.busBandPeerCache
  }

  buildBusBandPeerMap(routes) {
    const peersById = {}
    routes.forEach((route) => {
      peersById[route.id] = [ route ]
    })
    if (routes.length < 2) return peersById

    const samplesById = {}
    const boundsById = {}
    routes.forEach((route) => {
      const lines = this.rawBusRouteLines(route)
      samplesById[route.id] = this.samplePolylinePoints(lines, BUS_BAND_PEER_SAMPLE)
      boundsById[route.id] = this.boundsFromLonLatPoints(samplesById[route.id])
    })

    const parent = Object.fromEntries(routes.map((route) => [ route.id, route.id ]))
    const find = (id) => {
      if (parent[id] !== id) parent[id] = find(parent[id])
      return parent[id]
    }
    const unite = (left, right) => {
      const a = find(left)
      const b = find(right)
      if (a !== b) parent[b] = a
    }

    for (let i = 0; i < routes.length; i += 1) {
      for (let j = i + 1; j < routes.length; j += 1) {
        const left = routes[i]
        const right = routes[j]
        if (!this.lonLatBoundsOverlap(boundsById[left.id], boundsById[right.id])) continue
        if (!this.busRoutesShareCorridor(samplesById[left.id], this.rawBusRouteLines(right)) &&
          !this.busRoutesShareCorridor(samplesById[right.id], this.rawBusRouteLines(left))) {
          continue
        }
        unite(left.id, right.id)
      }
    }

    const groups = {}
    routes.forEach((route) => {
      const root = find(route.id)
      if (!groups[root]) groups[root] = []
      groups[root].push(route)
    })

    Object.values(groups).forEach((group) => {
      group.sort((left, right) => String(left.id).localeCompare(String(right.id)))
      group.forEach((route) => {
        peersById[route.id] = group
      })
    })

    return peersById
  }

  rawBusRouteLines(route) {
    const file = route?.file || route?.url
    const data = file ? this.geoJSONDataByUrl[file] : null
    if (!data) return []
    return this.extractRouteTracks(data, { includeDepot: false })
  }

  samplePolylinePoints(lines, count) {
    const points = []
    const line = (lines || []).reduce((best, current) => {
      if (!Array.isArray(current) || current.length < 2) return best
      if (!best || current.length > best.length) return current
      return best
    }, null)
    if (!line) return points

    const n = Math.max(2, Math.min(count, line.length))
    for (let i = 0; i < n; i += 1) {
      const index = Math.round((i / (n - 1)) * (line.length - 1))
      points.push(line[index])
    }
    return points
  }

  boundsFromLonLatPoints(points) {
    if (!points?.length) return null
    let minLon = Infinity
    let maxLon = -Infinity
    let minLat = Infinity
    let maxLat = -Infinity
    points.forEach(([ lon, lat ]) => {
      if (!Number.isFinite(lon) || !Number.isFinite(lat)) return
      minLon = Math.min(minLon, lon)
      maxLon = Math.max(maxLon, lon)
      minLat = Math.min(minLat, lat)
      maxLat = Math.max(maxLat, lat)
    })
    if (!Number.isFinite(minLon)) return null
    return { minLon, maxLon, minLat, maxLat }
  }

  lonLatBoundsOverlap(left, right, padDegrees = 0.0004) {
    if (!left || !right) return true
    return !(
      left.maxLon + padDegrees < right.minLon - padDegrees ||
      right.maxLon + padDegrees < left.minLon - padDegrees ||
      left.maxLat + padDegrees < right.minLat - padDegrees ||
      right.maxLat + padDegrees < left.minLat - padDegrees
    )
  }

  busRoutesShareCorridor(samplePoints, lines) {
    if (!samplePoints?.length || !lines?.length) return false
    let hits = 0
    samplePoints.forEach((point) => {
      const [ lon, lat ] = point
      if (!Number.isFinite(lon) || !Number.isFinite(lat)) return
      const distance = this.distancePointToLinesMeters(lon, lat, lines)
      if (distance <= BUS_OVERLAP_METERS) hits += 1
    })
    // Require a few shared samples so brief crossings do not count as corridor peers.
    return hits >= Math.min(3, Math.max(2, Math.floor(samplePoints.length / 4)))
  }

  distancePointToLinesMeters(lon, lat, lines) {
    let best = Infinity
    ;(lines || []).forEach((line) => {
      const distance = this.distancePointToPolylineMeters(lon, lat, line)
      if (distance < best) best = distance
    })
    return best
  }

  distancePointToPolylineMeters(lon, lat, line) {
    if (!Array.isArray(line) || line.length < 2) return Infinity
    let best = Infinity
    for (let i = 0; i < line.length - 1; i += 1) {
      const start = line[i]
      const finish = line[i + 1]
      const projection = this.projectLonLatOnSegment(lon, lat, start, finish)
      const meters = this.lonLatDistanceMeters(lon, lat, projection.projectedX, projection.projectedY)
      if (meters < best) best = meters
    }
    return best
  }

  lonLatDistanceMeters(lon1, lat1, lon2, lat2) {
    const dlon = (lon2 - lon1) * 111320 * Math.cos((lat1 * Math.PI) / 180)
    const dlat = (lat2 - lat1) * 110540
    return Math.hypot(dlon, dlat)
  }

  busRoutesNearLatLng(latlng, maxMeters = BUS_CLICK_HIT_METERS) {
    if (!latlng) return []
    const lon = Number(latlng.lng)
    const lat = Number(latlng.lat)
    if (!Number.isFinite(lon) || !Number.isFinite(lat)) return []

    return this.visibleBusBandRoutes().filter((route) => {
      const lines = this.rawBusRouteLines(route)
      return this.distancePointToLinesMeters(lon, lat, lines) <= maxMeters
    })
  }

  scheduleBusArrowRefresh() {
    if (this.busArrowRefreshTimer) clearTimeout(this.busArrowRefreshTimer)

    this.busArrowRefreshTimer = setTimeout(() => {
      this.busArrowRefreshTimer = null
      this.refreshBusRouteArrows()
    }, 80)
  }

  refreshBusRouteArrows() {
    const L = window.L
    const group = this.busArrowGroup
    if (!group || !this.map) return

    group.clearLayers()

    const zoom = this.map.getZoom() ?? 12
    if (zoom < BUS_ARROW_MIN_ZOOM) return

    const busRoutes = this.visibleRouteLayerIds()
      .filter((layerId) => this.layerLineDrawn(layerId))
      .map((layerId) => this.findRoute(layerId))
      .filter((route) => route?.city_id)

    if (busRoutes.length === 0) return

    const spacing = Math.max(180, 120 + (busRoutes.length * 20))
    // One-way-only routes use a 「單向」 badge; map arrows only mark ambiguous
    // urban one-way stretches (not freeway / 建國高架 / 公車專用道).
    const emphasisId = this.emphasizedRouteId()

    busRoutes.forEach((route) => {
      if (route.one_way) return

      const file = route.file || route.url
      const data = file ? this.geoJSONDataByUrl[file] : null
      if (!data) return

      const displayData = this.displayGeoJSON(data, route)
      const baseInk = this.routeDisplayColor(route) || route.color || "#666666"
      const primary = this.frequencyShadedColor(baseInk, route)
      const secondary = route.color_2 && String(route.color_2).toLowerCase() !== String(baseInk).toLowerCase()
        ? this.frequencyShadedColor(route.color_2, route)
        : null
      const arrowColors = secondary ? [ primary, secondary ] : [ primary ]
      const lines = (displayData.features || [])
        .filter((feature) => feature.properties?.feature_type === "route" && feature.geometry?.type === "LineString")
        .map((feature) => ({ coordinates: feature.geometry.coordinates, direction: String(feature.properties?.direction ?? "") }))
      if (lines.length === 0) return

      const emphasized = route.id === emphasisId || busRoutes.length === 1
      const index = this.busArrowSegmentIndex(lines)
      const stopsByDirection = this.busArrowStopsByDirection(displayData)
      lines.forEach((line, lineIndex) => {
        const needsArrow = (lng, lat, along) => this.busArrowNeeded(index, lineIndex, lng, lat, along)
        this.addBusArrowsAlongLine(line.coordinates, arrowColors, spacing, L, group, needsArrow, {
          emphasized,
          stopPoints: stopsByDirection.get(line.direction) || []
        })
      })
    })
  }

  busArrowSuppressCorridor(lng, lat) {
    return BUS_ARROW_SUPPRESS_BOXES.some(([ minLon, minLat, maxLon, maxLat ]) =>
      lng >= minLon && lng <= maxLon && lat >= minLat && lat <= maxLat
    )
  }

  busArrowStopsByDirection(displayData) {
    const byDirection = new Map()
    for (const feature of displayData?.features || []) {
      if (feature.properties?.feature_type !== "station" || feature.geometry?.type !== "Point") continue
      const direction = String(feature.properties?.direction ?? "")
      const coordinates = feature.geometry.coordinates
      if (!Array.isArray(coordinates) || coordinates.length < 2) continue
      if (!byDirection.has(direction)) byDirection.set(direction, [])
      byDirection.get(direction).push(coordinates)
    }
    return byDirection
  }

  // Segments of every direction of one route, bucketed on a local metre grid.
  busArrowSegmentIndex(lines) {
    const [ lon0, lat0 ] = lines[0].coordinates[0]
    const kx = 111320 * Math.cos((lat0 * Math.PI) / 180)
    const ky = 110540
    const cell = BUS_ARROW_INDEX_CELL_M
    const buckets = new Map()
    const toXY = ([ lon, lat ]) => [ (lon - lon0) * kx, (lat - lat0) * ky ]

    lines.forEach((line, lineIndex) => {
      let along = 0
      for (let i = 0; i < line.coordinates.length - 1; i += 1) {
        const [ ax, ay ] = toXY(line.coordinates[i])
        const [ bx, by ] = toXY(line.coordinates[i + 1])
        const length = Math.hypot(bx - ax, by - ay)
        const segment = { lineIndex, direction: line.direction, ax, ay, bx, by, length, along }
        for (let cx = Math.floor(Math.min(ax, bx) / cell); cx <= Math.floor(Math.max(ax, bx) / cell); cx += 1) {
          for (let cy = Math.floor(Math.min(ay, by) / cell); cy <= Math.floor(Math.max(ay, by) / cell); cy += 1) {
            const key = `${cx}:${cy}`
            if (!buckets.has(key)) buckets.set(key, [])
            buckets.get(key).push(segment)
          }
        }
        along += length
      }
    })

    return { toXY, cell, buckets, directions: lines.map((line) => line.direction) }
  }

  // Arrows only where direction is not obvious: a stretch the opposite
  // direction does not share (loops, one-way streets), or where the line
  // comes back over its own path. No arrows on 建國高架 / 公車專用道, or when
  // the opposite run is nearby and antiparallel (dual carriageway / tunnel).
  busArrowNeeded(index, lineIndex, lng, lat, along) {
    if (this.busArrowSuppressCorridor(lng, lat)) return false

    const [ x, y ] = index.toXY([ lng, lat ])
    const ownDirection = index.directions[lineIndex]
    const reach = Math.ceil(BUS_ARROW_CORRIDOR_M / index.cell)
    const cx = Math.floor(x / index.cell)
    const cy = Math.floor(y / index.cell)
    let shared = false
    let ownBearing = null
    let ownBearingDistance = Infinity
    const seen = new Set()
    const candidates = []

    for (let dx = -reach; dx <= reach; dx += 1) {
      for (let dy = -reach; dy <= reach; dy += 1) {
        for (const segment of index.buckets.get(`${cx + dx}:${cy + dy}`) || []) {
          if (seen.has(segment)) continue
          seen.add(segment)
          const vx = segment.bx - segment.ax
          const vy = segment.by - segment.ay
          const t = segment.length > 0
            ? Math.max(0, Math.min(1, (((x - segment.ax) * vx) + ((y - segment.ay) * vy)) / (segment.length ** 2)))
            : 0
          const distance = Math.hypot(x - (segment.ax + (vx * t)), y - (segment.ay + (vy * t)))
          const bearing = Math.atan2(vx, vy) * 180 / Math.PI
          if (segment.lineIndex === lineIndex) {
            const elsewhere = Math.abs(segment.along + (segment.length * t) - along) > BUS_ARROW_SELF_GAP_M
            if (elsewhere && distance <= BUS_ARROW_SELF_OVERLAP_M) return true
            if (distance < ownBearingDistance && segment.length > 1) {
              ownBearingDistance = distance
              ownBearing = bearing
            }
          } else if (segment.direction !== ownDirection) {
            candidates.push({ distance, bearing })
          }
        }
      }
    }

    for (const candidate of candidates) {
      if (candidate.distance <= BUS_ARROW_SHARED_M) {
        shared = true
        break
      }
      if (
        candidate.distance <= BUS_ARROW_CORRIDOR_M &&
        ownBearing != null &&
        this.busArrowAntiparallel(ownBearing, candidate.bearing)
      ) {
        shared = true
        break
      }
    }

    return !shared
  }

  busArrowAntiparallel(a, b) {
    let diff = Math.abs(a - b) % 360
    if (diff > 180) diff = 360 - diff
    return Math.abs(diff - 180) <= BUS_ARROW_ANTIPARALLEL_DEG
  }

  layerLineDrawn(layerId) {
    const group = this.layerGroups[layerId]
    return Boolean(group && this.map.hasLayer(group) && group.getLayers().length > 0)
  }

  addBusArrowsAlongLine(coordinates, colors, spacing, L, group, needsArrow = null, { emphasized = false, stopPoints = [] } = {}) {
    if (!coordinates || coordinates.length < 2) return

    const palette = (Array.isArray(colors) ? colors : [ colors ]).filter(Boolean)
    if (palette.length === 0) return

    const total = this.polylineLengthMeters(coordinates)
    if (total < (BUS_ARROW_EDGE_PAD_M * 2) + 40) return

    const step = Math.max(spacing, BUS_ARROW_BASE_SPACING_M * 0.75)
    const arrowClass = emphasized ? "bus-route-arrow bus-route-arrow--emphasized" : "bus-route-arrow"
    const size = emphasized ? 16 : 12
    const stopAlongs = this.busArrowStopAlongs(coordinates, stopPoints)

    this.busArrowDistances(coordinates, total, step, needsArrow, stopAlongs).forEach((distance, index) => {
      const sample = this.pointAndBearingAlongPolyline(coordinates, distance)
      if (!sample) return

      const color = palette[index % palette.length]
      const icon = L.divIcon({
        className: "bus-route-arrow-wrap",
        html: `<div class="${arrowClass}" style="--bus-arrow-color:${this.escapeHtml(color)};--bus-arrow-bearing:${sample.bearing.toFixed(1)}deg" aria-hidden="true"></div>`,
        iconSize: [ size, size ],
        iconAnchor: [ size / 2, size / 2 ]
      })

      group.addLayer(L.marker(L.latLng(sample.lat, sample.lng), {
        icon,
        pane: "busArrows",
        interactive: false,
        keyboard: false
      }))
    })
  }

  // Along-track metres of each stop projected onto the line (nearest vertex).
  busArrowStopAlongs(coordinates, stopPoints) {
    if (!stopPoints?.length || !coordinates?.length) return []

    return stopPoints.map(([ lng, lat ]) => {
      let best = 0
      let bestDistance = Infinity
      let along = 0
      for (let i = 0; i < coordinates.length; i += 1) {
        const [ plng, plat ] = coordinates[i]
        const distance = this.haversineMeters(lat, lng, plat, plng)
        if (distance < bestDistance) {
          bestDistance = distance
          best = along
        }
        if (i < coordinates.length - 1) {
          along += this.haversineMeters(plat, plng, coordinates[i + 1][1], coordinates[i + 1][0])
        }
      }
      return best
    })
  }

  busArrowRunFarFromStops(from, to, stopAlongs) {
    if (!stopAlongs.length) return true
    // Ignore stops that only touch the ends of the run (city → freeway → city).
    const innerFrom = from + BUS_ARROW_HIGHWAY_STOP_GAP_M
    const innerTo = to - BUS_ARROW_HIGHWAY_STOP_GAP_M
    if (innerTo <= innerFrom) return false
    return stopAlongs.every((along) => along < innerFrom || along > innerTo)
  }

  // Positions along the line: evenly spaced, but only inside runs where
  // needsArrow holds; a short run still gets one arrow at its middle.
  busArrowDistances(coordinates, total, step, needsArrow, stopAlongs = []) {
    const start = BUS_ARROW_EDGE_PAD_M
    const end = total - BUS_ARROW_EDGE_PAD_M
    if (!needsArrow) {
      const all = []
      for (let distance = start; distance <= end; distance += step) all.push(distance)
      return all
    }

    const runs = []
    let run = null
    let segmentIndex = 0
    let segmentStart = 0
    for (let distance = start; distance <= end; distance += BUS_ARROW_SAMPLE_M) {
      let point = null
      while (segmentIndex < coordinates.length - 1) {
        const [ lng0, lat0 ] = coordinates[segmentIndex]
        const [ lng1, lat1 ] = coordinates[segmentIndex + 1]
        const length = this.haversineMeters(lat0, lng0, lat1, lng1)
        if (segmentStart + length >= distance) {
          const t = length > 0 ? (distance - segmentStart) / length : 0
          point = { lng: lng0 + ((lng1 - lng0) * t), lat: lat0 + ((lat1 - lat0) * t) }
          break
        }
        segmentStart += length
        segmentIndex += 1
      }
      if (point && needsArrow(point.lng, point.lat, distance)) {
        if (run) run.to = distance
        else run = { from: distance, to: distance }
      } else if (run) {
        runs.push(run)
        run = null
      }
    }
    if (run) runs.push(run)

    return runs
      .filter((entry) => entry.to - entry.from >= BUS_ARROW_MIN_RUN_M)
      .filter((entry) => {
        const length = entry.to - entry.from
        // Freeway / tunnel / interchange: long, no stops nearby → no arrows.
        return !(length >= BUS_ARROW_HIGHWAY_RUN_M &&
          this.busArrowRunFarFromStops(entry.from, entry.to, stopAlongs))
      })
      .flatMap((entry) => {
        const length = entry.to - entry.from
        // Long urban one-way / loop runs thin out so a circulator is not packed.
        const runStep = length >= BUS_ARROW_VERY_LONG_RUN_M
          ? Math.max(step, BUS_ARROW_VERY_LONG_SPACING_M)
          : length >= BUS_ARROW_LONG_RUN_M
            ? Math.max(step, BUS_ARROW_LONG_SPACING_M)
            : step
        const count = Math.max(1, Math.floor(length / runStep))
        const gap = length / count
        return Array.from({ length: count }, (_, i) => entry.from + (gap * (i + 0.5)))
      })
  }

  pointAndBearingAlongPolyline(coordinates, targetMeters) {
    if (!coordinates || coordinates.length < 2) return null

    let traveled = 0
    const total = this.polylineLengthMeters(coordinates)
    const target = Math.max(0, Math.min(total, targetMeters))

    for (let i = 0; i < coordinates.length - 1; i += 1) {
      const start = coordinates[i]
      const finish = coordinates[i + 1]
      const seg = this.haversineMeters(start[1], start[0], finish[1], finish[0])
      if (traveled + seg >= target || i === coordinates.length - 2) {
        const ratio = seg > 0 ? Math.max(0, Math.min(1, (target - traveled) / seg)) : 0
        const lng = start[0] + ((finish[0] - start[0]) * ratio)
        const lat = start[1] + ((finish[1] - start[1]) * ratio)
        const bearing = this.bearingDegrees(start[1], start[0], finish[1], finish[0])
        return { lng, lat, bearing }
      }
      traveled += seg
    }

    const last = coordinates[coordinates.length - 1]
    const prev = coordinates[coordinates.length - 2]
    return {
      lng: last[0],
      lat: last[1],
      bearing: this.bearingDegrees(prev[1], prev[0], last[1], last[0])
    }
  }

  routeBoundsOverlap(leftId, rightId) {
    const left = this.layerGroups[leftId]
    const right = this.layerGroups[rightId]
    if (!left || !right) return true

    try {
      const leftBounds = left.getBounds()
      const rightBounds = right.getBounds()
      if (!leftBounds?.isValid?.() || !rightBounds?.isValid?.()) return true
      return leftBounds.intersects(rightBounds)
    } catch (_error) {
      return true
    }
  }

  routeLineCoordinates(data) {
    for (const feature of data.features || []) {
      const featureType = feature.properties?.feature_type
      if (featureType !== "route" && featureType !== "express_route") continue

      const coordinates = feature.geometry?.coordinates
      if (feature.geometry?.type === "LineString" && coordinates?.length >= 2) return coordinates
    }

    return []
  }

  offsetFeatureCoordinates(feature, offsetMeters, routeLine) {
    const geometry = feature.geometry
    if (!geometry) return feature

    if (geometry.type === "LineString") {
      return {
        ...feature,
        geometry: {
          ...geometry,
          coordinates: this.offsetLineStringCoordinates(geometry.coordinates, offsetMeters)
        }
      }
    }

    if (geometry.type === "MultiLineString") {
      return {
        ...feature,
        geometry: {
          ...geometry,
          coordinates: geometry.coordinates.map((line) => this.offsetLineStringCoordinates(line, offsetMeters))
        }
      }
    }

    if (geometry.type === "Point" && routeLine.length >= 2) {
      return {
        ...feature,
        geometry: {
          ...geometry,
          coordinates: this.offsetPointCoordinate(geometry.coordinates, routeLine, offsetMeters)
        }
      }
    }

    return feature
  }

  offsetLineStringCoordinates(coordinates, offsetMeters) {
    if (!coordinates || coordinates.length < 2 || offsetMeters === 0) return coordinates

    if (this.isNearlyClosedRing(coordinates)) {
      const circular = this.offsetCircularRing(coordinates, offsetMeters)
      if (circular) return circular

      const simplified = this.simplifyLineMeters(coordinates, Math.abs(offsetMeters) * 0.3)
      return this.removeOffsetLoops(this.offsetClosedRingCoordinates(simplified, offsetMeters), Math.abs(offsetMeters) * 4)
    }

    const arcs = this.circularArcRanges(coordinates)
    if (arcs.length) return this.offsetAroundCircularArcs(coordinates, arcs, offsetMeters)

    return this.offsetLineAvoidingTightLoops(coordinates, offsetMeters)
  }

  // Turnaround loops about the size of the offset balloon or knot when shifted;
  // draw those on the road itself. Circular arcs are handled before this.
  offsetLineAvoidingTightLoops(coordinates, offsetMeters) {
    const loops = this.tightLoopRanges(coordinates, Math.abs(offsetMeters))
    if (loops.length === 0) return this.offsetOpenStretch(coordinates, offsetMeters)

    const result = []
    let cursor = 0
    loops.forEach(([ first, last ]) => {
      if (first > cursor) result.push(...this.offsetOpenStretch(coordinates.slice(cursor, first + 1), offsetMeters))
      result.push(...coordinates.slice(first, last + 1))
      cursor = last
    })
    if (cursor < coordinates.length - 1) {
      result.push(...this.offsetOpenStretch(coordinates.slice(cursor), offsetMeters))
    }
    return result
  }

  offsetAroundCircularArcs(coordinates, arcs, offsetMeters) {
    const pieces = []
    let cursor = 0
    arcs.forEach((arc) => {
      if (arc.first > cursor) {
        pieces.push({
          circular: false,
          points: this.offsetLineAvoidingTightLoops(coordinates.slice(cursor, arc.first + 1), offsetMeters)
        })
      }
      pieces.push({
        circular: true,
        points: this.placeOnCircle(coordinates.slice(arc.first, arc.last + 1), arc.fit, offsetMeters)
      })
      cursor = arc.last
    })
    if (cursor < coordinates.length - 1) {
      pieces.push({
        circular: false,
        points: this.offsetLineAvoidingTightLoops(coordinates.slice(cursor), offsetMeters)
      })
    }

    const result = []
    pieces.forEach((piece) => {
      if (!piece.points?.length) return
      if (!result.length) {
        result.push(...piece.points)
        return
      }
      // Keep the circle's vertex where the road and the ring meet.
      if (piece.circular) result.pop()
      else piece.points = piece.points.slice(1)
      result.push(...piece.points)
    })
    return result
  }

  // Closed ring that is already a circle: scale about its center.
  offsetCircularRing(coordinates, offsetMeters) {
    const ring = this.uniqueRingCoordinates(coordinates)
    if (ring.length < 6) return null

    const kx = 111320 * Math.cos(ring[0][1] * Math.PI / 180)
    const ky = 110540
    let sx = 0
    let sy = 0
    ring.forEach(([ lng, lat ]) => {
      sx += lng * kx
      sy += lat * ky
    })
    const ux = sx / ring.length
    const uy = sy / ring.length
    const radii = ring.map(([ lng, lat ]) => Math.hypot((lng * kx) - ux, (lat * ky) - uy))
    const radius = radii.reduce((sum, value) => sum + value, 0) / radii.length
    const deviation = Math.max(...radii.map((value) => Math.abs(value - radius)))
    if (!this.circleFitUsable({ radius })) return null
    if (deviation > Math.max(ROUNDABOUT_FIT_METERS, radius * 0.08)) return null

    return this.placeOnCircle(coordinates, { ux, uy, kx, ky, radius }, offsetMeters)
  }

  circularArcRanges(coordinates) {
    const ranges = []
    const count = coordinates.length
    if (count < 6) return ranges

    const kx = 111320 * Math.cos(coordinates[0][1] * Math.PI / 180)
    const ky = 110540
    let index = 0
    while (index <= count - 6) {
      let fit = this.circleFromThree(coordinates[index], coordinates[index + 2], coordinates[index + 4], kx, ky)
      if (!this.circleFitUsable(fit)) {
        index += 1
        continue
      }

      let last = index + 4
      while (last + 1 < count && this.distanceToCircle(coordinates[last + 1], fit) <= ROUNDABOUT_FIT_METERS) {
        const next = last + 1
        if ((next - index) % 4 !== 0) {
          last = next
          continue
        }

        const mid = coordinates[index + Math.floor((next - index) / 2)]
        const refit = this.circleFromThree(coordinates[index], mid, coordinates[next], kx, ky)
        if (!this.circleFitUsable(refit) || this.maxDistanceToCircle(coordinates, index, next, refit) > ROUNDABOUT_FIT_METERS) break
        fit = refit
        last = next
      }

      const mid = coordinates[index + Math.floor((last - index) / 2)]
      const finalFit = this.circleFromThree(coordinates[index], mid, coordinates[last], kx, ky)
      if (this.circleFitUsable(finalFit) &&
        this.maxDistanceToCircle(coordinates, index, last, finalFit) <= ROUNDABOUT_FIT_METERS &&
        last - index >= 5 &&
        this.arcSweepDegrees(coordinates, index, last, finalFit) >= ROUNDABOUT_MIN_SWEEP_DEG) {
        ranges.push({ first: index, last, fit: finalFit })
        index = last
      } else {
        index += 1
      }
    }
    return ranges
  }

  placeOnCircle(coordinates, fit, offsetMeters) {
    const outward = this.circleOutwardMeters(coordinates, fit, offsetMeters)
    const nextRadius = Math.max(1, fit.radius + outward)
    const { ux, uy, kx, ky } = fit
    return coordinates.map(([ lng, lat ]) => {
      const x = (lng * kx) - ux
      const y = (lat * ky) - uy
      const radius = Math.hypot(x, y)
      if (radius < 0.01) return [ lng, lat ]
      const scale = nextRadius / radius
      return [ (ux + (x * scale)) / kx, (uy + (y * scale)) / ky ]
    })
  }

  // Positive offset sits to the right of travel. That moves out from the
  // center when the center is on the left (counter-clockwise around the ring).
  circleOutwardMeters(coordinates, fit, offsetMeters) {
    const start = coordinates[0]
    let next = coordinates[1]
    for (let index = 2; index < coordinates.length; index += 1) {
      const step = Math.hypot((next[0] - start[0]) * fit.kx, (next[1] - start[1]) * fit.ky)
      if (step >= 1) break
      next = coordinates[index]
    }
    const travelX = (next[0] - start[0]) * fit.kx
    const travelY = (next[1] - start[1]) * fit.ky
    const toCenterX = fit.ux - (start[0] * fit.kx)
    const toCenterY = fit.uy - (start[1] * fit.ky)
    const centerOnLeft = ((travelX * toCenterY) - (travelY * toCenterX)) >= 0
    return centerOnLeft ? offsetMeters : -offsetMeters
  }

  circleFromThree(a, b, c, kx, ky) {
    const ax = a[0] * kx
    const ay = a[1] * ky
    const bx = b[0] * kx
    const by = b[1] * ky
    const cx = c[0] * kx
    const cy = c[1] * ky
    const det = 2 * ((ax * (by - cy)) + (bx * (cy - ay)) + (cx * (ay - by)))
    if (Math.abs(det) < 1e-6) return null

    const a2 = (ax * ax) + (ay * ay)
    const b2 = (bx * bx) + (by * by)
    const c2 = (cx * cx) + (cy * cy)
    const ux = ((a2 * (by - cy)) + (b2 * (cy - ay)) + (c2 * (ay - by))) / det
    const uy = ((a2 * (cx - bx)) + (b2 * (ax - cx)) + (c2 * (bx - ax))) / det
    return { ux, uy, kx, ky, radius: Math.hypot(ax - ux, ay - uy) }
  }

  circleFitUsable(fit) {
    return Boolean(fit) && fit.radius >= ROUNDABOUT_MIN_RADIUS_METERS && fit.radius <= ROUNDABOUT_MAX_RADIUS_METERS
  }

  distanceToCircle(point, fit) {
    return Math.abs(Math.hypot((point[0] * fit.kx) - fit.ux, (point[1] * fit.ky) - fit.uy) - fit.radius)
  }

  maxDistanceToCircle(coordinates, first, last, fit) {
    let worst = 0
    for (let index = first; index <= last; index += 1) {
      worst = Math.max(worst, this.distanceToCircle(coordinates[index], fit))
    }
    return worst
  }

  arcSweepDegrees(coordinates, first, last, fit) {
    const angle = (point) => Math.atan2((point[1] * fit.ky) - fit.uy, (point[0] * fit.kx) - fit.ux)
    let sweep = 0
    let previous = angle(coordinates[first])
    for (let index = first + 1; index <= last; index += 1) {
      const next = angle(coordinates[index])
      let delta = next - previous
      if (delta > Math.PI) delta -= Math.PI * 2
      if (delta < -Math.PI) delta += Math.PI * 2
      sweep += delta
      previous = next
    }
    return Math.abs(sweep) * 180 / Math.PI
  }

  offsetOpenStretch(coordinates, offsetMeters) {
    // Filleted corners shorter than the offset fold into an "X" on the inner
    // side; collapse them to one vertex first, then clip any leftover knots.
    const simplified = this.simplifyLineMeters(coordinates, Math.abs(offsetMeters) * 0.3)
    return this.removeOffsetLoops(this.offsetOpenLineCoordinates(simplified, offsetMeters), Math.abs(offsetMeters) * 4)
  }

  // [first, last] vertex ranges where the line comes back within `offset` of
  // itself after a loop no longer than a circle of twice the offset's radius.
  tightLoopRanges(coordinates, offsetMeters) {
    const closeMeters = Math.min(Math.max(offsetMeters, 6), 30)
    // Beyond this a loop is a real street block and should keep its offset.
    const maxLength = Math.min(4 * Math.PI * offsetMeters, 400)
    const kx = 111320 * Math.cos(coordinates[0][1] * Math.PI / 180)
    const xy = coordinates.map(([ lng, lat ]) => [ lng * kx, lat * 110540 ])
    const ranges = []
    let first = 0
    while (first < xy.length - 2) {
      const [ x, y ] = xy[first]
      let travelled = 0
      let last = -1
      for (let index = first + 1; index < xy.length; index += 1) {
        travelled += Math.hypot(xy[index][0] - xy[index - 1][0], xy[index][1] - xy[index - 1][1])
        if (travelled > maxLength) break

        const gap = Math.hypot(xy[index][0] - x, xy[index][1] - y)
        if (gap <= closeMeters && travelled >= Math.max(gap * 4, offsetMeters * 2)) last = index
      }
      if (last > first) {
        ranges.push([ first, last ])
        first = last
      } else {
        first += 1
      }
    }
    return ranges
  }

  offsetOpenLineCoordinates(coordinates, offsetMeters) {

    if (coordinates.length === 2) {
      const bearing = this.bearingDegrees(
        coordinates[0][1], coordinates[0][0],
        coordinates[1][1], coordinates[1][0]
      )
      return coordinates.map((coordinate) => this.offsetCoordinate(coordinate, bearing + 90, offsetMeters))
    }

    const normals = []
    for (let index = 0; index < coordinates.length - 1; index += 1) {
      const start = coordinates[index]
      const end = coordinates[index + 1]
      normals.push(this.bearingDegrees(start[1], start[0], end[1], end[0]) + 90)
    }

    const result = [ this.offsetCoordinate(coordinates[0], normals[0], offsetMeters) ]

    for (let index = 1; index < coordinates.length - 1; index += 1) {
      const prevNormal = normals[index - 1]
      const nextNormal = normals[index]
      const prevA = this.offsetCoordinate(coordinates[index - 1], prevNormal, offsetMeters)
      const prevB = this.offsetCoordinate(coordinates[index], prevNormal, offsetMeters)
      const nextA = this.offsetCoordinate(coordinates[index], nextNormal, offsetMeters)
      const nextB = this.offsetCoordinate(coordinates[index + 1], nextNormal, offsetMeters)
      const miter = this.intersectOffsetEdges(prevA, prevB, nextA, nextB, Math.max(25, Math.abs(offsetMeters) * 4))
      result.push(miter || nextA)
    }

    result.push(this.offsetCoordinate(
      coordinates[coordinates.length - 1],
      normals[normals.length - 1],
      offsetMeters
    ))

    return result
  }

  simplifyLineMeters(coordinates, toleranceMeters) {
    if (!coordinates || coordinates.length < 3 || !(toleranceMeters > 1)) return coordinates

    const lat0 = coordinates[0][1]
    const kx = 111320 * Math.cos(lat0 * Math.PI / 180)
    const ky = 110540
    const xy = coordinates.map(([ lng, lat ]) => [ lng * kx, lat * ky ])
    const keep = new Uint8Array(coordinates.length)
    keep[0] = 1
    keep[coordinates.length - 1] = 1
    const stack = [ [ 0, coordinates.length - 1 ] ]

    while (stack.length) {
      const [ first, last ] = stack.pop()
      const [ ax, ay ] = xy[first]
      const [ bx, by ] = xy[last]
      const dx = bx - ax
      const dy = by - ay
      const lengthSq = (dx * dx) + (dy * dy)
      let worst = -1
      let worstDistance = toleranceMeters

      for (let index = first + 1; index < last; index += 1) {
        const [ px, py ] = xy[index]
        const t = lengthSq === 0 ? 0 : Math.max(0, Math.min(1, (((px - ax) * dx) + ((py - ay) * dy)) / lengthSq))
        const distance = Math.hypot(px - (ax + (dx * t)), py - (ay + (dy * t)))
        if (distance > worstDistance) {
          worstDistance = distance
          worst = index
        }
      }

      if (worst >= 0) {
        keep[worst] = 1
        stack.push([ first, worst ], [ worst, last ])
      }
    }

    return coordinates.filter((_coordinate, index) => keep[index])
  }

  // Cut small self-intersection knots (offset swallowtails) out of an offset
  // polyline. Only loops shorter than maxLoopMeters are removed so genuine
  // around-the-block loops in a route survive.
  removeOffsetLoops(coordinates, maxLoopMeters, window = 16) {
    if (!coordinates || coordinates.length < 4) return coordinates

    const lat0 = coordinates[0][1]
    const kx = 111320 * Math.cos(lat0 * Math.PI / 180)
    const ky = 110540
    const xy = coordinates.map(([ lng, lat ]) => [ lng * kx, lat * ky ])
    const fromXY = ([ x, y ]) => [ x / kx, y / ky ]
    const segmentHit = (p0, p1, q0, q1) => {
      const rx = p1[0] - p0[0]
      const ry = p1[1] - p0[1]
      const sx = q1[0] - q0[0]
      const sy = q1[1] - q0[1]
      const denom = (rx * sy) - (ry * sx)
      if (Math.abs(denom) < 1e-12) return null
      const t = (((q0[0] - p0[0]) * sy) - ((q0[1] - p0[1]) * sx)) / denom
      const u = (((q0[0] - p0[0]) * ry) - ((q0[1] - p0[1]) * rx)) / denom
      if (t <= 0 || t >= 1 || u <= 0 || u >= 1) return null
      return [ p0[0] + (rx * t), p0[1] + (ry * t) ]
    }

    const out = [ coordinates[0] ]
    let index = 0
    while (index < xy.length - 1) {
      let cut = null
      for (let other = Math.min(xy.length - 2, index + window); other >= index + 2; other -= 1) {
        const hit = segmentHit(xy[index], xy[index + 1], xy[other], xy[other + 1])
        if (!hit) continue

        let loop = Math.hypot(xy[index + 1][0] - hit[0], xy[index + 1][1] - hit[1])
        for (let step = index + 1; step < other; step += 1) {
          loop += Math.hypot(xy[step + 1][0] - xy[step][0], xy[step + 1][1] - xy[step][1])
        }
        loop += Math.hypot(hit[0] - xy[other][0], hit[1] - xy[other][1])
        if (loop > maxLoopMeters) continue

        cut = { other, hit }
        break
      }

      if (cut) {
        out.push(fromXY(cut.hit))
        xy[cut.other] = cut.hit
        index = cut.other
        continue
      }

      out.push(coordinates[index + 1])
      index += 1
    }

    return out
  }

  // Loop / circular buses: keep the ring closed after lateral offset so the
  // turnaround depot does not open into a visible gap.
  offsetClosedRingCoordinates(coordinates, offsetMeters) {
    const ring = this.uniqueRingCoordinates(coordinates)
    if (ring.length < 3) {
      const bearing = this.bearingDegrees(
        coordinates[0][1], coordinates[0][0],
        coordinates[1][1], coordinates[1][0]
      )
      return coordinates.map((coordinate) => this.offsetCoordinate(coordinate, bearing + 90, offsetMeters))
    }

    const count = ring.length
    const normals = []
    for (let index = 0; index < count; index += 1) {
      const start = ring[index]
      const end = ring[(index + 1) % count]
      normals.push(this.bearingDegrees(start[1], start[0], end[1], end[0]) + 90)
    }

    const maxMiter = Math.max(25, Math.abs(offsetMeters) * 4)
    const result = []
    for (let index = 0; index < count; index += 1) {
      const prevNormal = normals[(index - 1 + count) % count]
      const nextNormal = normals[index]
      const prevPoint = ring[(index - 1 + count) % count]
      const point = ring[index]
      const nextPoint = ring[(index + 1) % count]
      const prevA = this.offsetCoordinate(prevPoint, prevNormal, offsetMeters)
      const prevB = this.offsetCoordinate(point, prevNormal, offsetMeters)
      const nextA = this.offsetCoordinate(point, nextNormal, offsetMeters)
      const nextB = this.offsetCoordinate(nextPoint, nextNormal, offsetMeters)
      const miter = this.intersectOffsetEdges(prevA, prevB, nextA, nextB, maxMiter)
      result.push(miter || nextA)
    }

    result.push(result[0].slice())
    return result
  }

  uniqueRingCoordinates(coordinates) {
    if (!coordinates?.length) return []
    const first = coordinates[0]
    const last = coordinates[coordinates.length - 1]
    if (first[0] === last[0] && first[1] === last[1]) {
      return coordinates.slice(0, -1)
    }
    return coordinates.slice()
  }

  isNearlyClosedRing(coordinates, maxMeters = 80) {
    if (!coordinates || coordinates.length < 4) return false
    const first = coordinates[0]
    const last = coordinates[coordinates.length - 1]
    if (!first || !last) return false
    if (first[0] === last[0] && first[1] === last[1]) return true
    return this.lonLatDistanceMeters(first[0], first[1], last[0], last[1]) <= maxMeters
  }

  intersectOffsetEdges(a0, a1, b0, b1, maxMiterMeters) {
    const hit = this.lineIntersectionLonLat(a0, a1, b0, b1)
    if (!hit) return null

    const depth = this.planarMetersBetween(a1, hit)
    if (depth > maxMiterMeters) return null

    return hit
  }

  lineIntersectionLonLat(a0, a1, b0, b1) {
    const lat0 = (a0[1] + b0[1]) / 2
    const toLocal = ([ lng, lat ]) => ([
      lng * 111320 * Math.cos(lat0 * Math.PI / 180),
      lat * 110540
    ])
    const fromLocal = (x, y) => ([
      x / (111320 * Math.cos(lat0 * Math.PI / 180)),
      y / 110540
    ])

    const [ ax, ay ] = toLocal(a0)
    const [ a2x, a2y ] = toLocal(a1)
    const [ bx, by ] = toLocal(b0)
    const [ b2x, b2y ] = toLocal(b1)
    const adx = a2x - ax
    const ady = a2y - ay
    const bdx = b2x - bx
    const bdy = b2y - by
    const denom = (adx * bdy) - (ady * bdx)
    if (Math.abs(denom) < 1e-9) return null

    const t = (((bx - ax) * bdy) - ((by - ay) * bdx)) / denom
    if (!Number.isFinite(t) || t < -2 || t > 3) return null

    return fromLocal(ax + (adx * t), ay + (ady * t))
  }

  planarMetersBetween(left, right) {
    const dlon = (right[0] - left[0]) * 111320 * Math.cos(left[1] * Math.PI / 180)
    const dlat = (right[1] - left[1]) * 110540
    return Math.hypot(dlon, dlat)
  }

  offsetPointCoordinate(coordinate, lineCoordinates, offsetMeters) {
    const segmentIndex = this.nearestSegmentIndexOnLine(lineCoordinates, coordinate)
    const start = lineCoordinates[segmentIndex]
    const end = lineCoordinates[Math.min(lineCoordinates.length - 1, segmentIndex + 1)]
    const bearing = this.bearingDegrees(start[1], start[0], end[1], end[0])

    return this.offsetCoordinate(coordinate, bearing + 90, offsetMeters)
  }

  nearestSegmentIndexOnLine(lineCoordinates, point) {
    let bestIndex = 0
    let bestDistance = Infinity

    for (let index = 0; index < lineCoordinates.length - 1; index += 1) {
      const projected = this.projectOnSegmentCoordinates(point, lineCoordinates[index], lineCoordinates[index + 1])
      const distance = this.planarDistanceSquared(projected, point)

      if (distance < bestDistance) {
        bestDistance = distance
        bestIndex = index
      }
    }

    return bestIndex
  }

  projectOnSegmentCoordinates(point, start, end) {
    const dx = end[0] - start[0]
    const dy = end[1] - start[1]

    if (dx === 0 && dy === 0) return start

    const t = Math.max(0, Math.min(1, (
      (point[0] - start[0]) * dx + (point[1] - start[1]) * dy
    ) / (dx * dx + dy * dy)))

    return [ start[0] + t * dx, start[1] + t * dy ]
  }

  planarDistanceSquared(a, b) {
    const dx = a[0] - b[0]
    const dy = a[1] - b[1]

    return (dx * dx) + (dy * dy)
  }

  bearingAlongLine(coordinates, index) {
    const prev = coordinates[Math.max(0, index - 1)]
    const next = coordinates[Math.min(coordinates.length - 1, index + 1)]

    return this.bearingDegrees(prev[1], prev[0], next[1], next[0])
  }

  bearingDegrees(lat1, lng1, lat2, lng2) {
    const lat1Rad = lat1 * Math.PI / 180
    const lat2Rad = lat2 * Math.PI / 180
    const deltaLng = (lng2 - lng1) * Math.PI / 180
    const y = Math.sin(deltaLng) * Math.cos(lat2Rad)
    const x = Math.cos(lat1Rad) * Math.sin(lat2Rad) -
      Math.sin(lat1Rad) * Math.cos(lat2Rad) * Math.cos(deltaLng)

    return (Math.atan2(y, x) * 180 / Math.PI + 360) % 360
  }

  offsetCoordinate([ lng, lat ], bearingDegrees, distanceMeters) {
    const earthRadius = 6378137
    const bearing = bearingDegrees * Math.PI / 180
    const latRad = lat * Math.PI / 180
    const lngRad = lng * Math.PI / 180
    const angularDistance = distanceMeters / earthRadius
    const lat2 = Math.asin(
      Math.sin(latRad) * Math.cos(angularDistance) +
      Math.cos(latRad) * Math.sin(angularDistance) * Math.cos(bearing)
    )
    const lng2 = lngRad + Math.atan2(
      Math.sin(bearing) * Math.sin(angularDistance) * Math.cos(latRad),
      Math.cos(angularDistance) - Math.sin(latRad) * Math.sin(lat2)
    )

    return [ lng2 * 180 / Math.PI, lat2 * 180 / Math.PI ]
  }

  snapToRouteTracks(latlng, routeId) {
    const lines = this.routeTracksByRouteId[routeId] || []
    if (lines.length === 0) return latlng

    const snapped = this.nearestPointOnLines(latlng, lines)
    if (latlng.distanceTo(snapped) > MAX_SNAP_DISTANCE_METERS) return latlng

    return snapped
  }

  tracksForLinePrefix(linePrefix) {
    const lines = []

    this.routesWithRef(linePrefix).forEach((route) => {
      if (!this.layerVisible[route.id]) return

      const routeLines = this.routeTracksByRouteId[route.id] || []
      lines.push(...routeLines)
    })

    return lines
  }

  snapToTracks(latlng, linePrefix) {
    const lines = this.tracksForLinePrefix(linePrefix)
    if (lines.length === 0) return latlng

    const snapped = this.nearestPointOnLines(latlng, lines)
    if (latlng.distanceTo(snapped) > MAX_SNAP_DISTANCE_METERS) return latlng

    return snapped
  }

  nearestPointOnLines(latlng, lines) {
    let bestLatLng = latlng
    let bestDistance = Infinity

    lines.forEach((coordinates) => {
      for (let index = 0; index < coordinates.length - 1; index += 1) {
        const start = window.L.latLng(coordinates[index][1], coordinates[index][0])
        const end = window.L.latLng(coordinates[index + 1][1], coordinates[index + 1][0])
        const projected = this.projectLatLngOnSegment(latlng, start, end)
        const distance = latlng.distanceTo(projected)

        if (distance < bestDistance) {
          bestDistance = distance
          bestLatLng = projected
        }
      }
    })

    return bestLatLng
  }

  projectLatLngOnSegment(point, start, end) {
    const dx = end.lng - start.lng
    const dy = end.lat - start.lat

    if (dx === 0 && dy === 0) return start

    const t = Math.max(0, Math.min(1, (
      (point.lng - start.lng) * dx + (point.lat - start.lat) * dy
    ) / (dx * dx + dy * dy)))

    return window.L.latLng(start.lat + t * dy, start.lng + t * dx)
  }

  transferConnectionLayers(latlngs, kind) {
    const L = window.L
    const path = this.outOfStationTransferLatLngs(latlngs)

    if (kind === "passage") {
      return [
        L.polyline(path, {
          pane: this.outOfStationTransferPane,
          color: TRANSFER_LINE_COLOR_PASSAGE,
          weight: TRANSFER_LINE_WEIGHT_PASSAGE,
          opacity: 0.95,
          lineCap: "round",
          lineJoin: "round",
          className: "out-of-station-transfer-line out-of-station-transfer-line--passage"
        })
      ]
    }

    if (kind === "walk_transfer") {
      return [
        L.polyline(path, {
          pane: this.outOfStationTransferPane,
          color: TRANSFER_LINE_COLOR_WALK,
          weight: TRANSFER_LINE_WEIGHT_WALK,
          opacity: 0.9,
          lineCap: "round",
          lineJoin: "round",
          className: "out-of-station-transfer-line out-of-station-transfer-line--walk-transfer",
          dashArray: "2 6"
        })
      ]
    }

    // fare_discount — single dashed connector (no double-track style).
    return [
      L.polyline(path, {
        pane: this.outOfStationTransferPane,
        color: "#ffffff",
        weight: TRANSFER_LINE_WEIGHT_FARE_DISCOUNT + 3,
        opacity: 0.85,
        lineCap: "round",
        lineJoin: "round",
        className: "out-of-station-transfer-line out-of-station-transfer-line--fare-discount-casing",
        dashArray: "10 8"
      }),
      L.polyline(path, {
        pane: this.outOfStationTransferPane,
        color: TRANSFER_LINE_COLOR_FARE_DISCOUNT,
        weight: TRANSFER_LINE_WEIGHT_FARE_DISCOUNT,
        opacity: 1,
        lineCap: "round",
        lineJoin: "round",
        className: "out-of-station-transfer-line out-of-station-transfer-line--fare-discount",
        dashArray: "10 8"
      })
    ]
  }

  transferPopupHtml(label, kind) {
    const note = this.transferNoteForKind(kind)
    return `<strong>${label}</strong><br><span style="opacity:0.8">${note}</span>`
  }

  outOfStationTransferLatLngs(latlngs) {
    if (latlngs.length !== 2) return latlngs

    const [start, end] = latlngs
    const midLat = (start.lat + end.lat) / 2
    const midLng = (start.lng + end.lng) / 2
    const deltaLat = end.lat - start.lat
    const deltaLng = end.lng - start.lng
    const length = Math.hypot(deltaLat, deltaLng)
    const bulgeScale = 0.00045

    // HSR/TRA/MRT hubs often share one catalog point (台中、台南、高雄).
    // Draw a small loop so the passage stroke still appears.
    if (!(length > 1e-12)) {
      return [
        start,
        window.L.latLng(start.lat + bulgeScale, start.lng),
        window.L.latLng(start.lat + bulgeScale * 0.35, start.lng + bulgeScale),
        start
      ]
    }

    const bulge = window.L.latLng(
      midLat + (-deltaLng / length) * bulgeScale,
      midLng + (deltaLat / length) * bulgeScale
    )

    return [ start, bulge, end ]
  }

  isOutOfStationEndpoint(routeId, ref) {
    if (!routeId || !ref) return false

    return this.transferStationRefs(ref).some((stationRef) => {
      const key = this.stationKey(routeId, stationRef)
      if (!this.outOfStationEndpointKeys?.has(key)) return false

      // HSR uses numeric refs; show regular stations unless a linked metro line is also on.
      if (routeId === "taiwan_hsr") {
        return this.hasVisibleLinkedTransferRoute(routeId, stationRef)
      }

      return true
    })
  }

  hasVisibleLinkedTransferRoute(routeId, stationRef) {
    return (this.outOfStationTransfers || []).some((transfer) => {
      if (!transfer.routes?.includes(routeId)) return false

      const matchesEndpoint = transfer.endpoints?.some((endpoint) => {
        const endpointRoutes = this.expandTransferEndpointRouteIds(endpoint.route_id)
        if (!endpointRoutes.includes(routeId) && endpoint.route_id !== routeId) return false

        return this.transferStationRefs(endpoint.ref).includes(stationRef)
      })

      if (!matchesEndpoint) return false

      return transfer.routes.some((linkedRouteId) => {
        if (linkedRouteId === routeId) return false
        if (DANHAI_LAYER_IDS.has(routeId) && DANHAI_LAYER_IDS.has(linkedRouteId)) return false

        return this.layerVisible[linkedRouteId]
      })
    })
  }

  stationMarker(feature, latlng, color, routeRef, routeId) {
    const L = window.L
    const route = this.findRoute(routeId)
    const paint = (lineColor) => this.frequencyShadedColor(lineColor, route)
    const featureType = feature.properties?.feature_type

    if (featureType === "airport") {
      const lineColor = paint(feature.properties?.color || this.routeDisplayColor(route) || color)
      return this.circleMarkerAt(latlng, lineColor)
    }

    if (featureType !== "station" && featureType !== "angle_station") {
      return L.marker(latlng)
    }

    if (feature.properties?.feature_type === "angle_station" || feature.properties?.passenger_service === false) {
      const lineColor = paint(feature.properties?.color || this.routeDisplayColor(route) || color)
      const linePrefix = this.linePrefixForStationRef(feature.properties?.ref) || routeRef
      const position = this.snapToTracks(latlng, linePrefix)

      return this.angleStationMarkerAt(position, lineColor)
    }

    const stationRef = feature.properties?.ref

    if (this.isAirportMrtExpressTransferStation(routeId, stationRef)) {
      const position = this.snapToRouteTracks(latlng, "airport_mrt")

      return this.transferStationMarkerAt(position, [ AIRPORT_MRT_COMMUTER_COLOR, EXPRESS_LINE_COLOR ])
    }

    if (feature.properties?.express_service) {
      return this.expressStopMarkerAt(latlng, EXPRESS_LINE_COLOR)
    }

    const stationRefs = this.transferStationRefs(stationRef)
    const primaryStationRef = stationRefs[0]
    const linePrefix = this.linePrefixForStationRef(primaryStationRef) || routeRef
    const lineColor = paint(this.stationColorForRoute(routeId, feature, primaryStationRef, color))
    const outOfStation = this.isOutOfStationEndpoint(routeId, stationRef)
    const usesRouteTrackSnap = routeId === "airport_mrt" || routeId === "airport_mrt_express" || routeId === "circular_lrt"
    const position = outOfStation
      ? latlng
      : usesRouteTrackSnap
        ? this.snapToRouteTracks(latlng, routeId)
        : this.snapToTracks(latlng, linePrefix)

    if (outOfStation) return this.outOfStationMarkerAt(position, lineColor)

    const markerPane = this.markerPaneForRoute(route)
    const jointColors = this.jointBusStopColors(route, color)
    if (jointColors) {
      return this.jointBusStopMarkerAt(position, jointColors.map(paint), markerPane)
    }

    if (this.isTerminalStation(feature)) return this.terminalMarkerAt(position, lineColor, markerPane)

    return this.circleMarkerAt(position, lineColor, markerPane)
  }

  markerPaneForRoute(route) {
    return route?.city_id ? this.busStopMarkerPane : this.stationMarkerPane
  }

  // Joint-operator bus: two brand colours on one stop, matching the dual line ink.
  jointBusStopColors(route, fallbackColor = null) {
    if (!route?.city_id || !route.color_2) return null

    const primary = this.routeDisplayColor(route) || fallbackColor || route.color
    if (!primary) return null
    if (String(route.color_2).toLowerCase() === String(primary).toLowerCase()) return null

    return [ primary, route.color_2 ]
  }

  registerStationLabel(feature, layer, route) {
    const featureType = feature.properties?.feature_type
    if (featureType !== "station" && featureType !== "angle_station" && featureType !== "airport") return
    if (featureType === "station" && feature.properties?.passenger_service === false) return

    const name = this.stationLabelName(feature)
    if (!name) return

    const latlng = layer.getLatLng?.()
    if (!latlng) return

    const ref = feature.properties?.ref || ""
    const routeId = route?.id
    const direction = feature.properties?.direction
    const key = `${routeId}:${ref}:${featureType}:${direction ?? ""}`
    const priority = this.stationLabelPriority(feature, routeId, ref)

    this.stationLabelEntries ||= new Map()
    if (!this.stationLabelEntries.has(routeId)) this.stationLabelEntries.set(routeId, new Map())
    const routeEntries = this.stationLabelEntries.get(routeId)
    routeEntries.delete(key)
    routeEntries.set(key, {
      key,
      routeId,
      layerId: routeId,
      name,
      latlng,
      priority,
      direction
    })
  }

  stationLabelName(feature) {
    const name = this.featureDisplayName(feature)
    if (!name) return ""

    const platform = (this.isEnglishLocale() && feature.properties?.platform_en) || feature.properties?.platform
    if (!platform || name.includes(platform)) return name
    return `${name} ${platform}`
  }

  stationLabelPriority(feature, routeId, stationRef) {
    if (this.isAirportMrtExpressTransferStation(routeId, stationRef)) return 3
    if (this.isOutOfStationEndpoint(routeId, stationRef)) return 3
    if (this.isCrossSystemTransferRef(stationRef)) return 3
    if (this.shouldShowInStationTransferMarker(stationRef, routeId)) return 3
    if ((stationRef || "").includes(";")) return 3
    if (this.isTerminalStation(feature)) return 2
    return 1
  }

  clearStationLabelsForLayer(layerId) {
    const routeIds = new Set(this.routesToLoad(layerId).map((route) => route?.id).filter(Boolean))
    routeIds.add(layerId)
    routeIds.forEach((routeId) => this.stationLabelEntries?.delete(routeId))
  }

  routeLabelFocusId() {
    if (this.initialRouteIdValue) return this.initialRouteIdValue
    if (this.selectedRouteId && this.visibleRouteLayerIds().length === 1) return this.selectedRouteId
    return null
  }

  scheduleStationLabelRefresh() {
    if (this.stationLabelRefreshTimer) clearTimeout(this.stationLabelRefreshTimer)
    this.stationLabelRefreshTimer = setTimeout(() => {
      this.stationLabelRefreshTimer = null
      this.refreshStationLabels()
    }, 120)
  }

  refreshStationLabels() {
    if (!this.map || !this.stationLabelGroup || !window.L) return

    this.stationLabelGroup.clearLayers()

    const focusRouteId = this.routeLabelFocusId()
    const bounds = this.map.getBounds().pad(0.08)
    let candidates

    if (focusRouteId) {
      // Route detail: show every station name, parked beside the stroke.
      // Do not clip to the current viewport — the route page fits the whole
      // line and tests/readers expect a label for each listed stop.
      const focusRouteIds = new Set(this.routesToLoad(focusRouteId).map((route) => route?.id).filter(Boolean))
      focusRouteIds.add(focusRouteId)

      candidates = [ ...focusRouteIds ]
        .flatMap((routeId) => [ ...(this.stationLabelEntries?.get(routeId)?.values() || []) ])
        .sort((a, b) => b.priority - a.priority || a.name.localeCompare(b.name, "zh-Hant"))
    } else {
      const zoom = this.map.getZoom() ?? 0
      if (zoom < STATION_LABEL_PRIORITY_ZOOM) return

      const minPriority = zoom >= STATION_LABEL_MIN_ZOOM ? 1 : 2
      const busStopsVisible = zoom >= BUS_STOP_MARKER_MIN_ZOOM
      candidates = [ ...(this.stationLabelEntries?.values() || []) ]
        .flatMap((routeEntries) => [ ...routeEntries.values() ])
        .filter((entry) => {
          if (entry.priority < minPriority || !bounds.contains(entry.latlng)) return false
          if (!busStopsVisible && this.findRoute(entry.routeId)?.city_id) return false
          return true
        })
        .sort((a, b) => b.priority - a.priority || a.name.length - b.name.length)
    }

    candidates = this.dedupeNearbyBidirectionalStationLabels(candidates)

    const placed = []
    const skipCollision = Boolean(focusRouteId)
    const oppositeSide = { left: "right", right: "left", above: "below", below: "above" }

    candidates.forEach((entry) => {
      const point = this.map.latLngToContainerPoint(entry.latlng)
      const width = Math.min(10 + entry.name.length * 10, 176)
      const height = 18
      const preferred = this.stationLabelSideForEntry(entry)
      const sides = skipCollision
        ? [ preferred ]
        : [ preferred, oppositeSide[preferred], "right", "left", "above", "below" ]
          .filter((side, index, list) => list.indexOf(side) === index)

      let layout = null
      for (const side of sides) {
        const candidate = this.stationLabelLayout(side, width, height, point)
        if (skipCollision) {
          layout = candidate
          break
        }
        const collides = placed.some((other) => !(
          candidate.box.right < other.left ||
          candidate.box.left > other.right ||
          candidate.box.bottom < other.top ||
          candidate.box.top > other.bottom
        ))
        if (!collides) {
          layout = candidate
          break
        }
      }
      if (!layout) return

      if (!skipCollision) placed.push(layout.box)
      this.stationLabelGroup.addLayer(this.buildStationNameLabelMarker(entry, width, height, layout.iconAnchor))
    })
  }

  // Same route, same name, opposite (or nearby) stops: one label when zoomed
  // out. Opposite-kerb labels are parked on outer sides of the road, so box
  // collision never drops the twin — merge by distance instead.
  dedupeNearbyBidirectionalStationLabels(candidates) {
    if (!this.map || candidates.length < 2) return candidates

    const zoom = this.map.getZoom() ?? 0
    if (zoom >= STATION_LABEL_PAIR_KEEP_BOTH_ZOOM) return candidates

    const mergePx = Math.max(
      STATION_LABEL_PAIR_MERGE_PX,
      this.metersToContainerPixels(STATION_LABEL_PAIR_MERGE_METERS, candidates[0]?.latlng) || 0
    )
    const kept = []
    const used = new Set()

    candidates.forEach((entry, index) => {
      if (used.has(index)) return

      const point = this.map.latLngToContainerPoint(entry.latlng)
      let best = entry
      let count = 1
      let sumX = point.x
      let sumY = point.y

      for (let otherIndex = index + 1; otherIndex < candidates.length; otherIndex += 1) {
        if (used.has(otherIndex)) continue
        const other = candidates[otherIndex]
        if (other.name !== entry.name) continue
        if (entry.routeId && other.routeId && entry.routeId !== other.routeId) continue

        const otherPoint = this.map.latLngToContainerPoint(other.latlng)
        if (Math.hypot(point.x - otherPoint.x, point.y - otherPoint.y) > mergePx) continue

        used.add(otherIndex)
        count += 1
        sumX += otherPoint.x
        sumY += otherPoint.y
        if ((other.priority || 0) > (best.priority || 0)) best = other
      }

      if (count > 1) {
        const mid = this.map.containerPointToLatLng([ sumX / count, sumY / count ])
        best = { ...best, latlng: mid, paired: true }
      }
      kept.push(best)
    })

    return kept
  }

  metersToContainerPixels(meters, latlng) {
    if (!this.map || !(meters > 0) || !latlng) return 0

    const lat = Number(latlng.lat)
    if (!Number.isFinite(lat)) return 0
    const mpp = 156543.03392 * Math.cos((lat * Math.PI) / 180) / (2 ** (this.map.getZoom() ?? 0))
    if (!(mpp > 0)) return 0
    return meters / mpp
  }

  // Place labels beside the stroke (perpendicular to local route bearing), not on it.
  // Paired opposite-kerb labels sit on the road centreline — park above/below.
  stationLabelSideForEntry(entry) {
    if (entry?.paired) {
      const bearing = this.stationLabelRouteBearing(entry)
      if (bearing == null) return "above"
      const rad = bearing * Math.PI / 180
      return Math.abs(Math.cos(rad)) >= Math.abs(Math.sin(rad)) ? "above" : "right"
    }

    const bearing = this.stationLabelRouteBearing(entry)
    if (bearing == null) return "right"

    const perp = (bearing + 90) % 360
    const rad = perp * Math.PI / 180
    const east = Math.sin(rad)
    const north = Math.cos(rad)
    if (Math.abs(east) >= Math.abs(north)) return east >= 0 ? "right" : "left"
    return north >= 0 ? "above" : "below"
  }

  stationLabelRouteBearing(entry) {
    const lines = this.routeTracksByRouteId?.[entry.routeId] || []
    if (!lines.length || !entry.latlng) return null

    const point = [ entry.latlng.lng, entry.latlng.lat ]
    let bestBearing = null
    let bestDistance = Infinity

    lines.forEach((coordinates) => {
      if (!Array.isArray(coordinates) || coordinates.length < 2) return
      const index = this.nearestSegmentIndexOnLine(coordinates, point)
      const start = coordinates[index]
      const end = coordinates[Math.min(coordinates.length - 1, index + 1)]
      if (!start || !end) return
      const projected = this.projectOnSegmentCoordinates(point, start, end)
      const distance = this.planarDistanceSquared(projected, point)
      if (distance >= bestDistance) return
      bestDistance = distance
      bestBearing = this.bearingDegrees(start[1], start[0], end[1], end[0])
    })

    return bestBearing
  }

  stationLabelLayout(side, width, height, point, gap = 16) {
    switch (side) {
      case "left":
        return {
          iconAnchor: [ width + gap, height / 2 ],
          box: {
            left: point.x - gap - width,
            right: point.x - gap,
            top: point.y - (height / 2),
            bottom: point.y + (height / 2)
          }
        }
      case "above":
        return {
          iconAnchor: [ width / 2, height + gap ],
          box: {
            left: point.x - (width / 2),
            right: point.x + (width / 2),
            top: point.y - gap - height,
            bottom: point.y - gap
          }
        }
      case "below":
        return {
          iconAnchor: [ width / 2, -gap ],
          box: {
            left: point.x - (width / 2),
            right: point.x + (width / 2),
            top: point.y + gap,
            bottom: point.y + gap + height
          }
        }
      case "right":
      default:
        return {
          iconAnchor: [ -gap, height / 2 ],
          box: {
            left: point.x + gap,
            right: point.x + gap + width,
            top: point.y - (height / 2),
            bottom: point.y + (height / 2)
          }
        }
    }
  }

  buildStationNameLabelMarker(entry, width, height, iconAnchor = [ -12, height / 2 ]) {
    const L = window.L

    return L.marker(entry.latlng, {
      interactive: false,
      keyboard: false,
      pane: this.stationLabelPane,
      zIndexOffset: 100 + (entry.priority || 1),
      icon: L.divIcon({
        className: "station-name-label-icon",
        html: `<span class="station-name-label">${this.escapeHtml(entry.name)}</span>`,
        iconSize: [ width, height ],
        iconAnchor
      })
    })
  }

  terminalMarkerAt(latlng, color, pane = this.stationMarkerPane) {
    const L = window.L
    const safeColor = color || "#666666"
    const size = Math.max(this.stationMarkerRadius() + 4, 10)
    const html = `<div class="terminal-station-marker" aria-hidden="true" style="--terminal-line-color:${safeColor}"></div>`

    return L.marker(latlng, {
      icon: L.divIcon({
        className: "terminal-station-icon",
        html,
        iconSize: [ size, size ],
        iconAnchor: [ size / 2, size / 2 ]
      }),
      pane,
      zIndexOffset: 520
    })
  }

  transferStationMarkerAt(latlng, colors) {
    const L = window.L
    const [leftColor, rightColor] = colors
    const safeLeft = leftColor || "#666666"
    const safeRight = rightColor || safeLeft
    const { width, height } = this.transferStationMarkerDimensions()

    const html = `
      <div class="transfer-station-marker" style="width:${width}px;height:${height}px" aria-hidden="true">
        <div class="transfer-station-marker__half" style="background-color:${safeLeft}"></div>
        <div class="transfer-station-marker__half" style="background-color:${safeRight}"></div>
      </div>
    `

    const iconWidth = width + 4
    const iconHeight = height + 4

    return L.marker(latlng, {
      icon: L.divIcon({
        className: "transfer-station-icon",
        html,
        iconSize: [ iconWidth, iconHeight ],
        iconAnchor: [ iconWidth / 2, iconHeight / 2 ]
      }),
      pane: this.stationMarkerPane,
      zIndexOffset: 500
    })
  }

  jointBusStopMarkerAt(latlng, colors, pane = this.busStopMarkerPane) {
    const L = window.L

    return L.marker(latlng, {
      icon: this.jointBusStopIcon(colors),
      pane,
      jointStop: true,
      interactive: true,
      keyboard: false
    })
  }

  jointBusStopIcon(colors) {
    const L = window.L
    const [ leftColor, rightColor ] = colors
    const safeLeft = this.escapeHtml(leftColor || "#666666")
    const safeRight = this.escapeHtml(rightColor || leftColor || "#666666")
    const diameter = Math.max(this.stationMarkerRadius() * 2, 8)
    const box = diameter + 3
    const html = `<div class="bus-joint-stop-marker" style="width:${diameter}px;height:${diameter}px" aria-hidden="true"><div class="bus-joint-stop-marker__half" style="background-color:${safeLeft}"></div><div class="bus-joint-stop-marker__half" style="background-color:${safeRight}"></div></div>`

    return L.divIcon({
      className: "bus-joint-stop-icon",
      html,
      iconSize: [ box, box ],
      iconAnchor: [ box / 2, box / 2 ]
    })
  }

  transferStationMarkerDimensions() {
    const diameter = Math.max((this.stationMarkerRadius() * 2) + 2, 10)

    return {
      width: diameter + 2,
      height: Math.max(Math.round(diameter * 0.68), 8)
    }
  }

  transferStationRefs(ref) {
    if (!ref || !ref.includes(";")) return ref ? [ ref ] : []

    return ref.split(";").map((part) => part.trim()).filter(Boolean)
  }

  coordinateIndexRefs(routeId, ref) {
    const parts = this.transferStationRefs(ref)
    if (parts.length <= 1) return parts

    if (routeId === "taiwan_hsr") {
      return parts.filter((part) => /^\d{2}$/.test(part))
    }

    if (this.isTraRoute(routeId)) {
      return parts.filter((part) => /^\d{3,4}(-[A-Z]+)?$/.test(part))
    }

    return parts.filter((part) => !/^\d{3,4}(-[A-Z]+)?$/.test(part) && !/^\d{2}$/.test(part))
  }

  linePrefixForStationRef(stationRef) {
    return stationRef?.match(/^[A-Z]+/)?.[0] || null
  }

  traRouteForLineRef(lineRef) {
    return (this.routesManifest.tra || []).find((route) => route.ref === lineRef) || null
  }

  colorForStationRef(stationRef) {
    if (!stationRef) return null

    const junction = stationRef.match(/^(\d+)-([A-Z]+)$/)
    if (junction) {
      const lineRef = junction[2]
      const traRoute = this.traRouteForLineRef(lineRef)
      if (traRoute) return this.routeDisplayColor(traRoute) || traRoute.color || TRA_BRAND_COLOR

      const routes = this.routesForSystemRef("tra", lineRef)
      if (routes.length > 0) return this.routeDisplayColor(routes[0]) || routes[0].color

      return TRA_BRAND_COLOR
    }

    if (/^\d+$/.test(stationRef)) {
      if (stationRef.length <= 2) {
        const hsrRoutes = this.routesForSystemRef("hsr", "HSR")
        const hsrRoute = hsrRoutes[0] || (Array.isArray(this.routesManifest.hsr) ? this.routesManifest.hsr[0] : null)
        if (hsrRoute) return this.routeDisplayColor(hsrRoute) || hsrRoute.color || LAYER_COLORS.hsr
      }

      return TRA_BRAND_COLOR
    }

    if (/^G[1-6]$/i.test(stationRef)) {
      const maokongRoutes = this.routesForSystemRef("other", "MG")
      const maokong = maokongRoutes.find((route) => route.id === "maokong_gondola")
      if (maokong) return this.routeDisplayColor(maokong) || maokong.color
    }

    const prefix = this.linePrefixForStationRef(stationRef)
    if (!prefix) return null

    const routes = this.routesForLinePrefix(prefix)
    if (routes.length === 0) return null

    if (prefix === "A") {
      const visibleIds = new Set(this.visibleRouteLayerIds())
      if (visibleIds.has("airport_mrt_express") && !visibleIds.has("airport_mrt")) {
        const expressRoute = routes.find((route) => route.id === "airport_mrt_express")
        if (expressRoute) return EXPRESS_LINE_COLOR
      }

      const airportRoute = routes.find((route) => route.id === "airport_mrt")
      if (airportRoute) return AIRPORT_MRT_COMMUTER_COLOR
    }

    if (routes.length === 1) return this.routeDisplayColor(routes[0]) || routes[0].color

    const mainRoute = routes.find((route) => !route.branch_of)
    const branchRoute = routes.find((route) => route.branch_of)

    if (this.isBranchStationRef(stationRef, prefix)) {
      return this.routeDisplayColor(branchRoute) || branchRoute?.color || this.routeDisplayColor(mainRoute) || mainRoute?.color
    }

    return this.routeDisplayColor(mainRoute) || mainRoute?.color || routes[0].color
  }

  isBranchStationRef(stationRef, linePrefix) {
    if (!stationRef || !linePrefix) return false
    if (linePrefix === "A") return false

    return /^[A-Z]+\d+A$/.test(stationRef)
  }

  expressStopMarkerAt(latlng, color) {
    const L = window.L
    const safeColor = color || EXPRESS_LINE_COLOR
    const html = [
      '<div class="express-stop-marker" aria-hidden="true" style="background-color:',
      safeColor,
      '"></div>'
    ].join("")

    return L.marker(latlng, {
      icon: L.divIcon({
        className: "express-stop-station-icon",
        html,
        iconSize: [ 22, 22 ],
        iconAnchor: [ 11, 11 ]
      }),
      pane: this.stationMarkerPane,
      zIndexOffset: 700
    })
  }

  angleStationMarkerAt(latlng, color) {
    const L = window.L
    const safeColor = color || "#00AFE2"
    const html = `<div class="angle-station-marker" aria-hidden="true" style="border-color:${safeColor}"></div>`

    return L.marker(latlng, {
      icon: L.divIcon({
        className: "angle-station-icon",
        html,
        iconSize: [ 16, 16 ],
        iconAnchor: [ 8, 8 ]
      }),
      pane: this.stationMarkerPane,
      zIndexOffset: 550
    })
  }

  outOfStationMarkerAt(latlng, _color) {
    const L = window.L

    const html = `<div class="out-of-station-marker" aria-hidden="true" style="background-color:${OUT_OF_STATION_MARKER_COLOR}"></div>`

    return L.marker(latlng, {
      icon: L.divIcon({
        className: "out-of-station-station-icon",
        html,
        iconSize: [ 14, 14 ],
        iconAnchor: [ 7, 7 ]
      }),
      pane: this.stationMarkerPane,
      zIndexOffset: 600
    })
  }

  stationMarkerRadius() {
    const zoom = this.map?.getZoom() ?? 12

    if (zoom <= 10) return 3
    if (zoom <= 12) return 4
    if (zoom <= 14) return 5

    return 6
  }

  stationMarkersVisibleAtZoom() {
    return (this.map?.getZoom() ?? STATION_MARKER_MIN_ZOOM) >= STATION_MARKER_MIN_ZOOM
  }

  busStopMarkersVisibleAtZoom() {
    const focusId = this.routeLabelFocusId()
    if (focusId && this.findRoute(focusId)?.city_id) return true

    return (this.map?.getZoom() ?? 0) >= BUS_STOP_MARKER_MIN_ZOOM
  }

  // Zoomed out, stations are noise: hide their markers and the transfer
  // lines / ovals that sit between them. Bus poles use a higher zoom floor.
  syncStationMarkerVisibility() {
    if (!this.map) return

    const railVisible = this.stationMarkersVisibleAtZoom()
    const busVisible = this.busStopMarkersVisibleAtZoom()

    if (this.stationMarkersShown !== railVisible) {
      this.stationMarkersShown = railVisible
      const pane = this.map.getPane(this.stationMarkerPane)
      if (pane) pane.style.display = railVisible ? "" : "none"
      ;[ this.outOfStationTransferGroup, this.crossSystemInStationTransferGroup, this.inStationTransferGroup ].forEach((group) => {
        if (!group) return
        if (railVisible && !this.map.hasLayer(group)) group.addTo(this.map)
        else if (!railVisible && this.map.hasLayer(group)) this.map.removeLayer(group)
      })
    }

    if (this.busStopMarkersShown !== busVisible) {
      this.busStopMarkersShown = busVisible
      const busPane = this.map.getPane(this.busStopMarkerPane)
      if (busPane) busPane.style.display = busVisible ? "" : "none"
    }
  }

  handleStationCanvasClick(event) {
    const L = window.L
    const railVisible = this.stationMarkersVisibleAtZoom()
    const busVisible = this.busStopMarkersVisibleAtZoom()
    if (!railVisible && !busVisible) return
    if (!L) return
    if (this.map.dragging?.moved?.()) return
    if (event.target?.closest?.(".leaflet-marker-icon, .leaflet-popup, .leaflet-control")) return

    const containerPoint = this.map.mouseEventToContainerPoint(event)
    if (this.vehicleCanvas?.entryAt?.(containerPoint)) return

    const layerPoint = this.map.containerPointToLayerPoint(containerPoint)
    const panes = []
    if (railVisible) panes.push(this.stationMarkerPane)
    if (busVisible) panes.push(this.busStopMarkerPane)

    let hit = null
    for (const paneName of panes) {
      const renderer = this.map?._paneRenderers?.[paneName]
      if (!(renderer instanceof L.Canvas)) continue
      for (let order = renderer._drawFirst; order; order = order.next) {
        const layer = order.layer
        if (layer.options.interactive !== false && layer._containsPoint?.(layerPoint)) {
          hit = layer
          break
        }
      }
      if (hit) break
    }
    if (!hit) return

    event.stopPropagation()
    event.preventDefault()
    hit.fire("click", {
      latlng: hit.getLatLng?.() || this.map.containerPointToLatLng(containerPoint),
      layerPoint,
      containerPoint,
      originalEvent: event
    })
  }

  circleMarkerAt(latlng, color, pane = this.stationMarkerPane) {
    const L = window.L

    return L.circleMarker(latlng, {
      radius: this.stationMarkerRadius(),
      fillColor: color,
      color: "#ffffff",
      weight: 1.5,
      opacity: 1,
      fillOpacity: 0.95,
      pane
    })
  }

  bindFeaturePopup(feature, layer, routeId) {
    if (this.isRouteLineFeature(feature)) {
      this.bindRouteLinePopup(layer, routeId)
      return
    }

    const name = this.featureDisplayName(feature)
    if (!name) return

    const ref = feature.properties?.ref
    const isAirport = this.isAirportFeature(feature)
    const line = DANHAI_LAYER_IDS.has(routeId)
      ? (feature.properties?.line || (
        routeId === "danhai_lanhai" ? this.t("sections.lanhai") : this.t("sections.lushan")
      ))
      : routeId === "taoyuan_airport_skytrain"
        ? this.skytrainLineLabel(feature)
        : feature.properties?.line
    const airportCode = feature.properties?.airport_code || ref
    const label = isAirport
      ? (airportCode ? `${airportCode} · ${name}` : name)
      : (ref && !this.findRoute(routeId)?.city_id ? `${ref} ${name}` : name)
    const subtitle = line ? `<br><span style="opacity:0.8">${line}</span>` : ""
    const terminalLabel = this.terminalStationLabel(feature)
    const terminalNote = terminalLabel ? `<br><span style="opacity:0.8">${terminalLabel}</span>` : ""
    const boardingRole = feature.properties?.boarding_role
    const boardingRoleNote = boardingRole === "board"
      ? `<br><span style="opacity:0.8">${this.t("bus.board_stop")}</span>`
      : boardingRole === "alight"
        ? `<br><span style="opacity:0.8">${this.t("bus.alight_stop")}</span>`
        : ""
    const transferKind = ref ? this.transferKindByEndpointKey?.get(this.stationKey(routeId, ref)) : null
    const transferNote = transferKind
      ? `<br><span style="opacity:0.8">${this.transferNoteForKind(transferKind)}</span>`
      : this.isOutOfStationEndpoint(routeId, ref)
        ? `<br><span style="opacity:0.8">${this.t("popup.out_of_station")}</span>`
        : ""
    const expressNote = this.isAirportMrtExpressStop(ref) && (routeId === "airport_mrt" || routeId === "airport_mrt_express")
      ? `<br><span style="opacity:0.8">${this.t("popup.express_meet")}</span>`
      : feature.properties?.express_service
        ? `<br><span style="opacity:0.8">${this.t("popup.express_stop")}</span>`
        : ""
    const boardingAreaNote = feature.properties?.passenger_service === false
      ? ""
      : feature.properties?.boarding_area === "secured"
        ? `<br><span style="opacity:0.8">${this.t("popup.secured_boarding")}</span>`
        : feature.properties?.boarding_area === "public"
          ? `<br><span style="opacity:0.8">${this.t("popup.public_boarding")}</span>`
          : ""
    const directionNote = feature.properties?.note
      ? `<br><span style="opacity:0.8">${feature.properties.note}</span>`
      : ""
    const noPassengerServiceNote = feature.properties?.feature_type === "angle_station" ||
      feature.properties?.passenger_service === false
      ? `<br><span style="opacity:0.8">${this.t("popup.no_passenger")}</span>`
      : ""
    const airportKindNote = isAirport
      ? `<br><span style="opacity:0.8">${this.t("explore.airport_kind")}</span>`
      : ""
    const popup = `<strong>${this.escapeHtml(label)}</strong>${subtitle}${airportKindNote}${terminalNote}${boardingRoleNote}${boardingAreaNote}${noPassengerServiceNote}${directionNote}${transferNote}${expressNote}`
    const isBus = this.routeIsBus(routeId)

    layer.bindPopup(() => {
      if (isBus) {
        const info = this.busStopInfoHtml(feature, routeId, name)
        return info
      }

      return popup
    }, { maxWidth: 420, className: isAirport ? "airport-popup" : "station-popup" })
    layer.on("popupopen", () => {
      // Airports are endpoints on a flight arc — keep the name popup only.
      // Schedule lives in the route inspector details tab.
      if (isAirport) return

      if (ref) {
        this.openStationBoard({ routeId, ref, name })
        // Float panel carries the full board; close the brief name popup.
        layer.closePopup?.()
        return
      }

      if (isBus) {
        const root = layer.getPopup()?.getElement()
        this.hydrateBusStopPopup(root, feature, routeId, name)
      }
    })
  }

  isRouteLineFeature(feature) {
    const featureType = feature?.properties?.feature_type
    return featureType === "route" || featureType === "express_route"
  }

  bindRouteLinePopup(layer, routeId) {
    const route = this.findRoute(routeId)
    const name = this.escapeHtml(this.routeDisplayName(route) || routeId)
    const termini = this.escapeHtml(this.busTerminiLabel(route))
    const popup = `
      <div class="map-route-popup">
        <span class="map-route-popup__name">${name}${termini ? ` <span class="route-termini">${termini}</span>` : ""}</span>
      </div>
    `

    // Keep a Leaflet popup as fallback, but primary UX is the float panel —
    // map-level clicks otherwise close popups before they are seen.
    layer.bindPopup(popup)
    if (typeof layer.setStyle === "function") {
      layer.options.interactive = true
      layer.options.bubblingMouseEvents = false
    }

    if (!layer._routeMapClickBound) {
      layer._routeMapClickBound = true
      layer.on("click", (event) => {
        if (event?.originalEvent?.metaKey || event?.originalEvent?.ctrlKey || event?.originalEvent?.shiftKey) return
        if (window.L?.DomEvent) {
          window.L.DomEvent.stop(event)
        }
        layer.closePopup?.()
        const latlng = event?.latlng
        const nearby = this.busRoutesNearLatLng(latlng)
        const byId = new Map()
        nearby.forEach((route) => {
          if (route?.id) byId.set(route.id, route)
        })
        if (!byId.has(routeId)) {
          const clicked = this.findRoute(routeId)
          if (clicked) byId.set(routeId, clicked)
        }
        const routes = Array.from(byId.values())
        void this.inspectRoute(routeId)
        if (routes.length > 1) {
          this.openMultiRouteInfoPanel({ routes, latlng, primaryRouteId: routeId })
        } else if (this.stationBoardEl?.querySelector(".route-overlap-panel")) {
          this.stationBoardEl.hidden = true
        }
      })
    }
  }

  // Route clicks on the map drive the bottom-right inspector instead of a popup.
  async inspectRoute(routeId) {
    if (!routeId || !this.findRoute(routeId)) return
    if (!this.layerVisible[routeId]) {
      await this.previewRoute(routeId)
      return
    }
    this.selectedRouteId = routeId
    this.syncRouteSelectionUI()
    this.applyRouteEmphasis()
    await this.displayRouteStops(routeId)
  }

  routeViaRepeatsName(route) {
    const name = String(this.routeDisplayName(route) || "")
    if (!name || !route?.via) return false
    if (name.includes(String(route.via))) return true
    return Boolean(route.via_en) && name.includes(String(route.via_en))
  }

  routeViaText(route) {
    if (this.isEnglishLocale() && route.via_en) {
      return /^(via|detour via|extended to|skips)\b/i.test(route.via_en) ? route.via_en : `${this.t("explore.route_via")} ${route.via_en}`
    }
    return /^經|繞駛|繞經/.test(route.via) ? route.via : `經${route.via}`
  }

  routeInfoDetailRows(route, routeId) {
    const row = (label, value) =>
      `<div class="route-info-panel__row"><span class="route-info-panel__label">${this.escapeHtml(this.t(label))}</span><span>${this.escapeHtml(value)}</span></div>`
    const rows = []
    const operator = this.routeOperatorLabel(route)
    const terminals = this.busRouteTerminalLabels(routeId)
    if (operator) rows.push(row("explore.route_operator", operator))
    if (route?.via && !this.routeViaRepeatsName(route) && this.isEnglishLocale() && route.via_en) {
      const detour = route.via_en.match(/^detour via (.+)$/i)?.[1]
      rows.push(detour ? row("explore.route_detour", detour) : row("explore.route_via", route.via_en.replace(/^via /i, "")))
    } else if (route?.via && !this.routeViaRepeatsName(route)) {
      const detour = route.via.match(/^(?:繞駛|繞經)(.+)$/)?.[1]
      rows.push(detour ? row("explore.route_detour", detour) : row("explore.route_via", route.via.replace(/^經由?/, "")))
    }
    if (terminals) rows.push(row("explore.route_terminals", terminals))
    return rows
  }

  renderRouteDetailsTab(route) {
    if (!this.hasRouteDetailsPanelTarget || !route) return
    const panel = this.routeDetailsPanelTarget
    if (panel.dataset.routeId === route.id) return

    panel.dataset.routeId = route.id
    const rows = this.routeInfoDetailRows(route, route.id)
    const mode = this.routeTransportMode(route.id)
    const waterAir = mode === "ferry" || mode === "flight"
    const details = route.city_id
      ? `<div class="bus-route-details" data-bus-route-details="${this.escapeHtml(route.id)}"><p class="bus-route-details__status">${this.escapeHtml(this.t("bus_detail.loading"))}</p></div>`
      : waterAir
        ? `<div class="bus-route-details" data-water-air-route-details="${this.escapeHtml(route.id)}"><p class="bus-route-details__status">${this.escapeHtml(this.t("water_air_detail.loading"))}</p></div>`
        : ""
    const staticNotes = [
      this.busOneWayLabel(route),
      this.busServiceNoteLabel(route),
      this.busDetourHoursLabel(route)
    ].filter(Boolean)
    const noteLabels = [
      this.busOneWayLabel(route),
      this.busOffDaysLabel(route.off_days),
      this.busServiceNoteLabel(route),
      this.busDetourHoursLabel(route)
    ].filter(Boolean)
    panel.innerHTML = `<div class="route-info-panel">
      <div class="route-info-panel__off-days" data-route-notes-host data-static-notes="${this.escapeHtml(JSON.stringify(staticNotes))}">${this.routeNotesMarqueeHtml(noteLabels)}</div>
      ${rows.length ? `<div class="route-info-panel__details">${rows.join("")}</div>` : ""}
      ${details}
    </div>`
    if (route.city_id) this.loadBusRouteDetails(route.id, panel)
    else if (waterAir) this.loadWaterAirRouteDetails(route.id, panel)
  }

  async loadWaterAirRouteDetails(routeId, panel) {
    this.waterAirRouteDetailsCache ||= {}
    const host = () => panel.querySelector(`[data-water-air-route-details="${CSS.escape(routeId)}"]`)

    try {
      this.waterAirRouteDetailsCache[routeId] ||= fetch(`/api/water_air_route_details?route_id=${encodeURIComponent(routeId)}`)
        .then((response) => {
          if (!response.ok) throw new Error(`water/air route details ${response.status}`)
          return response.json()
        })
      const details = await this.waterAirRouteDetailsCache[routeId]
      const target = host()
      if (!target) return
      if (details?.error) delete this.waterAirRouteDetailsCache[routeId]
      target.innerHTML = this.renderWaterAirRouteDetails(details)
    } catch (_error) {
      delete this.waterAirRouteDetailsCache[routeId]
      const target = host()
      if (target) target.innerHTML = `<p class="bus-route-details__status">${this.escapeHtml(this.t("water_air_detail.error"))}</p>`
    }
  }

  renderWaterAirRouteDetails(details) {
    const esc = (value) => this.escapeHtml(String(value ?? ""))
    const en = this.isEnglishLocale()
    if (!details || details.error) {
      return `<p class="bus-route-details__status">${esc(this.t("water_air_detail.unavailable"))}</p>`
    }

    const labelFor = (entry) => {
      if (!entry) return ""
      return en ? (entry.en || entry.zh || "") : (entry.zh || entry.en || "")
    }
    const section = (title, body) => body
      ? `<section class="bus-route-details__section"><h4>${esc(title)}</h4>${body}</section>`
      : ""

    const operator = en
      ? (details.operator_en || details.operator)
      : (details.operator || details.operator_en)
    const operatorRow = operator
      ? `<div class="bus-route-details__row"><span>${esc(operator)}${details.airline_code ? ` (${esc(details.airline_code)})` : ""}</span></div>`
      : ""

    const headways = (details.headways || []).map((row) => {
      const ride = row.ride_minutes_legs?.length
        ? esc(this.t("water_air_detail.ride_legs", { minutes: row.ride_minutes_legs.join("+") }))
        : row.ride_minutes
          ? esc(this.t("water_air_detail.ride", { minutes: row.ride_minutes }))
          : ""
      return `<div class="bus-route-details__row"><span>${esc(labelFor(row.direction_label))} · ${esc(labelFor(row.calendar_label))}</span><span>${esc(row.start)}–${esc(row.end)} ${esc(this.t("water_air_detail.every", { minutes: row.every }))}${ride ? ` · ${ride}` : ""}</span></div>`
    }).join("")

    const isFlight = details.mode === "flight"
    const tripsByDirection = {}
    ;(details.trips || []).forEach((row) => {
      const key = isFlight ? String(row.direction || "both") : `${row.direction}|${row.calendar}`
      tripsByDirection[key] ||= { direction: row.direction_label, calendar: row.calendar_label, rows: [] }
      tripsByDirection[key].rows.push(row)
    })
    const trips = Object.values(tripsByDirection).map((group) => {
      const title = isFlight
        ? labelFor(group.direction)
        : `${labelFor(group.direction)} · ${labelFor(group.calendar)}`
      const lines = group.rows.map((row) => {
        if (isFlight) {
          const line = en ? (row.line_en || row.line_zh) : (row.line_zh || row.line_en)
          const fallback = [
            row.flight,
            [ String(row.dep || row.times?.[0] || "").replaceAll(":", ""),
              String(row.arr || row.times?.[1] || "").replaceAll(":", "") ].filter(Boolean).join("->"),
            labelFor(row.calendar_label)
          ].filter(Boolean).join(" ")
          return `<li class="bus-route-details__flight-line">${esc(line || fallback)}</li>`
        }

        const flight = row.flight ? `<span class="bus-route-details__flight">${esc(row.flight)}</span> ` : ""
        return `<li>${flight}${esc(row.dep || row.times?.[0] || "")} → ${esc(row.arr || row.times?.[1] || "")}</li>`
      }).join("")
      const count = isFlight
        ? ""
        : `<span>${esc(this.t("water_air_detail.trip_count", { count: group.rows.length }))}</span>`
      return `<div class="bus-route-details__trip-group"><div class="bus-route-details__row"><span>${esc(title)}</span>${count}</div><ul>${lines}</ul></div>`
    }).join("")

    const source = details.source
      ? `<p class="bus-route-details__note">${esc(details.source)}</p>`
      : ""

    return [
      section(this.t("water_air_detail.operator"), operatorRow),
      isFlight ? "" : section(this.t("water_air_detail.headways"), headways),
      section(this.t(isFlight ? "water_air_detail.flights" : "water_air_detail.trips"), trips),
      source
    ].join("")
  }

  async loadBusRouteDetails(routeId, panel) {
    this.busRouteDetailsCache ||= {}
    const host = () => panel.querySelector(`[data-bus-route-details="${CSS.escape(routeId)}"]`)

    try {
      this.busRouteDetailsCache[routeId] ||= fetch(`/api/bus_route_details?route_id=${encodeURIComponent(routeId)}`)
        .then((response) => {
          if (!response.ok) throw new Error(`bus route details ${response.status}`)
          return response.json()
        })
      const details = await this.busRouteDetailsCache[routeId]
      const target = host()
      if (!target) return
      if (details?.error) delete this.busRouteDetailsCache[routeId]
      target.innerHTML = this.renderBusRouteDetails(details)
      const notesHost = panel.querySelector("[data-route-notes-host]")
      if (notesHost && Array.isArray(details?.off_days)) {
        let staticNotes = []
        try { staticNotes = JSON.parse(notesHost.dataset.staticNotes || "[]") } catch (_error) { staticNotes = [] }
        const oneWay = staticNotes.find((label) => label === this.t("bus.one_way"))
        const rest = staticNotes.filter((label) => label !== oneWay)
        const noteLabels = [ oneWay, this.busOffDaysLabel(details.off_days), ...rest ].filter(Boolean)
        notesHost.innerHTML = this.routeNotesMarqueeHtml(noteLabels)
      }
    } catch (_error) {
      delete this.busRouteDetailsCache[routeId]
      const target = host()
      if (target) target.innerHTML = `<p class="bus-route-details__status">${this.escapeHtml(this.t("bus_detail.error"))}</p>`
    }
  }

  renderBusRouteDetails(details) {
    const esc = (value) => this.escapeHtml(String(value ?? ""))
    if (!details || details.error) {
      return `<p class="bus-route-details__status">${esc(this.t("bus_detail.unavailable"))}</p>`
    }

    const directionLabel = (direction, label = null) => {
      const target = direction === 1 ? details.departure_stop : details.destination_stop
      const text = target
        ? this.t("bus_detail.towards", { stop: target })
        : this.t(direction === 1 ? "sections.inbound" : "sections.outbound")
      return label ? `${label} · ${text}` : text
    }
    const section = (title, body) => body
      ? `<section class="bus-route-details__section"><h4>${esc(title)}</h4>${body}</section>`
      : ""

    const hours = (details.service_hours || []).map((row) => {
      const weekday = row.first && row.last ? `${row.first}–${row.last}` : ""
      // TDX HolidayFirst/LastBusTime is the 例假日 window (weekends + national holidays).
      const holiday = row.holiday_first && row.holiday_last ? `${row.holiday_first}–${row.holiday_last}` : ""
      const holidayNote = holiday && holiday !== weekday
        ? `（${esc(this.t("bus_detail.statutory_holiday"))} ${esc(holiday)}）`
        : ""
      return weekday || holiday
        ? `<div class="bus-route-details__row"><span>${esc(directionLabel(row.direction, row.label))}</span><span>${esc(weekday || holiday)}${holidayNote}</span></div>`
        : ""
    }).join("")

    const block = (label, data) => {
      if (!data) return ""
      const lines = []
      ;(data.frequencies || []).forEach((band) => {
        const headway = band.min_headway === band.max_headway || band.max_headway == null
          ? band.min_headway
          : `${band.min_headway}–${band.max_headway}`
        lines.push(`<li>${esc(band.start)}–${esc(band.end)} ${esc(this.t("bus_detail.every", { minutes: headway }))}</li>`)
      })
      if (data.departures?.length) {
        const headwayText = !data.headway
          ? ""
          : data.headway.min === data.headway.max
            ? this.t("bus_detail.headway_single", { minutes: data.headway.min })
            : this.t("bus_detail.headway_range", { min: data.headway.min, max: data.headway.max })
        const headway = headwayText ? ` · ${esc(headwayText)}` : ""
        const bandsEnd = (data.frequencies || []).map((band) => band.end).filter(Boolean).sort().at(-1)
        const count = bandsEnd && data.departures[0] >= bandsEnd
          ? this.t("bus_detail.departure_count_after", { time: bandsEnd, count: data.departure_count })
          : this.t("bus_detail.departure_count", { count: data.departure_count })
        lines.push(`<li>${esc(count)}${headway}
          <details><summary>${esc(this.t("bus_detail.show_departures"))}</summary>
            <div class="bus-route-details__times">${data.departures.map((time) => `<span>${esc(time)}</span>`).join("")}</div>
          </details></li>`)
      }
      return lines.length
        ? `<div class="bus-route-details__block"><span class="bus-route-details__tag">${esc(label)}</span><ul>${lines.join("")}</ul></div>`
        : ""
    }
    const schedules = (details.schedules || []).map((row) => {
      const body = block(this.t("bus_detail.weekday"), row.weekday) +
        block(this.t("bus_detail.weekend"), row.weekend) +
        block(this.t("bus_detail.saturday"), row.saturday) +
        block(this.t("bus_detail.sunday"), row.sunday)
      if (!body) return ""

      const label = row.dog_bus ? this.t("bus_detail.dog_bus") : row.label
      const badge = row.dog_bus
        ? `<span class="bus-route-details__dog-badge">${esc(this.t("bus_detail.dog_bus"))}</span>`
        : ""
      const title = row.dog_bus
        ? `${badge}<strong>${esc(directionLabel(row.direction))}</strong>`
        : `<strong>${esc(directionLabel(row.direction, label))}</strong>`
      return `<div class="bus-route-details__direction${row.dog_bus ? " bus-route-details__direction--dog" : ""}">${title}${body}</div>`
    }).join("")

    const fare = details.fare || {}
    const fareLines = []
    if (fare.free) fareLines.push(esc(this.t("bus_detail.free")))
    const method = details.ticket_description ||
      (fare.pricing ? this.t(`bus_detail.pricing_${fare.pricing}`) : "")
    if (method) fareLines.push(esc(method))
    if (fare.prices?.length) {
      const byClass = new Map()
      fare.prices.forEach((price) => {
        const list = byClass.get(price.fare_class) || []
        list.push(price)
        byClass.set(price.fare_class, list)
      })
      fareLines.push([ ...byClass.entries() ].map(([ klass, rows ]) => {
        const label = this.t(`bus_detail.fare_classes.${klass}`)
        const cash = rows.find((row) => row.payment === "cash" || !row.payment)
        const card = rows.find((row) => row.payment === "card")
        if (card && cash && Number(card.price) !== Number(cash.price)) {
          return `${esc(label)} ${esc(this.t("bus_detail.card_cash_prices", { card: card.price, cash: cash.price }))}`
        }
        return `${esc(label)} ${esc(cash?.price ?? card?.price)}`
      }).join(" · ") + ` ${esc(this.t("bus_detail.currency"))}`)
    }
    if (fare.adult_range?.length === 2) {
      const [ min, max ] = fare.adult_range
      fareLines.push(`${esc(this.t("bus_detail.fare_classes.adult"))} ${esc(min === max ? min : `${min}–${max}`)} ${esc(this.t("bus_detail.currency"))}`)
    }

    const zones = (fare.buffer_zones || []).map((zone) =>
      `<li>${esc(directionLabel(zone.direction))}：${esc(zone.from)}－${esc(zone.to)}</li>`
    ).join("")
    const bufferBody = zones
      ? `<ul>${zones}</ul>`
      : details.buffer_zone_description ? `<p>${esc(details.buffer_zone_description)}</p>` : ""

    const fleet = details.fleet
    const fleetRow = (label, row) =>
      `<div class="bus-route-details__row"><span>${esc(label)}</span><span>${esc(this.t("bus_detail.fleet_share", { share: row.share, count: row.count }))}</span></div>`
    const typeRows = (fleet?.types || []).map((kind) => fleetRow([
      kind.vehicle_class && this.t(`bus_detail.vehicle_classes.${kind.vehicle_class}`),
      kind.power && this.t(`bus_detail.vehicle_powers.${kind.power}`),
      kind.low_floor && this.t("bus_detail.vehicle_types.low_floor")
    ].filter(Boolean).join(" · "), kind)).join("")
    const modelRows = (fleet?.models || []).map((model) => fleetRow(model.name, model)).join("")
    const fleetNote = fleet
      ? `<p class="bus-route-details__status">${esc(this.t("bus_detail.fleet_note", { count: fleet.vehicle_count }))}</p>`
      : ""

    const body = [
      section(this.t("bus_detail.service_hours"), hours),
      section(this.t("bus_detail.vehicle_types_common"), typeRows && `${typeRows}${modelRows ? "" : fleetNote}`),
      section(this.t("bus_detail.vehicle_models_common"), modelRows && `${modelRows}${fleetNote}`),
      section(this.t("bus_detail.schedule"), schedules),
      section(this.t("bus_detail.fare"), fareLines.map((line) => `<p>${line}</p>`).join("")),
      section(this.t("bus_detail.buffer_zone"), bufferBody)
    ].join("")

    return body || `<p class="bus-route-details__status">${esc(this.t("bus_detail.unavailable"))}</p>`
  }

  openMultiRouteInfoPanel({ routes = [], latlng = null, primaryRouteId = null } = {}) {
    this.ensureExploreUi()
    const panel = this.stationBoardEl
    const list = Array.from(routes || []).filter((route) => route?.id)
    if (!panel || list.length === 0) return
    this.clearBusStopGroupHighlight()
    if (list.length === 1) {
      void this.inspectRoute(list[0].id)
      return
    }

    const title = this.escapeHtml(this.t("explore.route_overlap_title"))
    const cards = list.map((route) => {
      const routeId = route.id
      const name = this.escapeHtml(this.routeDisplayName(route) || routeId)
      const termini = this.escapeHtml(this.busTerminiLabel(route))
      const ref = this.escapeHtml(route.ref || "")
      const baseColor = this.routeDisplayColor(route) || route.color || "#64748b"
      const shaded = this.frequencyShadedColor(baseColor, route)
      const shaded2 = route.color_2 ? this.frequencyShadedColor(route.color_2, route) : ""
      const color = this.escapeHtml(shaded)
      const swatchStyle = shaded2
        ? `background-image:linear-gradient(90deg, ${color} 50%, ${this.escapeHtml(shaded2)} 50%)`
        : `background:${color}`
      const operator = this.escapeHtml(this.routeOperatorLabel(route) || "")
      const via = this.escapeHtml(route.via || "")
      const active = routeId === primaryRouteId ? " is-primary" : ""
      const meta = [ operator, via ].filter(Boolean).join(" · ")
      const effectiveTrips = this.frequencyTrips(route)
      const shade = route.city_id
        ? ` data-frequency-swatch="1" data-frequency-color="${this.escapeHtml(baseColor)}"${route.color_2 ? ` data-frequency-color-2="${this.escapeHtml(route.color_2)}"` : ""} data-frequency-city="${this.escapeHtml(route.city_id)}"${route.daily_trips != null && route.daily_trips !== "" ? ` data-frequency-weekday-trips="${this.escapeHtml(String(route.daily_trips))}"` : ""}${route.holiday_trips != null && route.holiday_trips !== "" ? ` data-frequency-holiday-trips="${this.escapeHtml(String(route.holiday_trips))}"` : ""}${effectiveTrips > 0 ? ` data-frequency-trips="${this.escapeHtml(String(effectiveTrips))}"` : ""}`
        : ""
      return `<button type="button" class="route-overlap-card${active}" data-overlap-route="${this.escapeHtml(routeId)}">
        <span class="route-overlap-card__meta">
          <span class="route-info-panel__swatch" style="${swatchStyle}"${shade}></span>
          ${ref ? `<span class="route-info-panel__ref">${ref}</span>` : ""}
          <span class="route-overlap-card__name">${name}</span>
          ${termini ? `<span class="route-termini">${termini}</span>` : ""}
        </span>
        ${meta ? `<span class="route-overlap-card__sub">${meta}</span>` : ""}
      </button>`
    }).join("")

    panel.hidden = false
    panel.innerHTML = `
      <div class="map-float-panel__head">
        <strong>${title}</strong>
        <button type="button" class="map-float-panel__close" data-station-board-close>&times;</button>
      </div>
      <div class="route-overlap-panel">${cards}</div>
    `
    panel.querySelector("[data-station-board-close]")?.addEventListener("click", () => {
      panel.hidden = true
    })
    panel.querySelectorAll("[data-overlap-route]").forEach((card) => {
      card.addEventListener("click", () => {
        const routeId = card.getAttribute("data-overlap-route")
        if (!routeId) return
        panel.querySelectorAll("[data-overlap-route]").forEach((other) => other.classList.toggle("is-primary", other === card))
        void this.inspectRoute(routeId)
      })
    })

    if (latlng && this.map?.panTo && this.map.getBounds && !this.map.getBounds().pad(-0.2).contains(latlng)) {
      this.map.panTo(latlng, { animate: true })
    }
  }

  routeOperatorLabel(route) {
    if (!route) return ""
    const names = this.isEnglishLocale()
      ? [
        route.operator_en || route.operator || route.airline_en || route.airline,
        route.operator_2_en || route.operator_2
      ]
      : [
        route.operator || route.operator_en || route.airline || route.airline_en,
        route.operator_2 || route.operator_2_en
      ]
    const sep = this.isEnglishLocale() ? ", " : "、"
    return names.filter(Boolean).join(sep)
  }

  busTerminiLabel(route) {
    if (!route?.city_id) return ""

    const from = this.normalizeBusTerminusName(
      this.localizedName(route.departure, route.departure_en)
    )
    const to = this.normalizeBusTerminusName(
      this.localizedName(route.destination, route.destination_en)
    )
    if (!from || !to || from === to) return from || ""

    return this.isEnglishLocale() ? `${from} – ${to}` : `${from}－${to}`
  }

  // Display-only terminus aliases (stop poles / TDX names stay unchanged).
  normalizeBusTerminusName(name) {
    let text = String(name || "")
    if (!text) return text

    // 南港花園社區一/二/… are the same terminus for display; drop the unit number.
    text = text
      .replace(/^南港花園社區[一二三四五六七八九十\d]+$/u, "南港花園社區")
      .replace(/^Nangang Garden Community\s*[0-9IVXivx]+$/i, "Nangang Garden Community")
      .replace(/^NanGang Public Housing\s*[0-9IVXivx]+$/i, "Nangang Garden Community")
    // Buses that TDX ends at 萬坪公園 serve the Banqiao MRT side for riders.
    if (text === "萬坪公園") return "捷運板橋站"
    if (/^Wanping Park$/i.test(text)) return "MRT Banqiao Sta."
    return text
  }

  busRouteTerminalLabels(routeId) {
    return this.busTerminiLabel(this.findRoute(routeId))
  }

  visitRouteMap(routeId) {
    if (!routeId) return
    const href = `/routes/${encodeURIComponent(routeId)}`
    if (window.Turbo?.visit) window.Turbo.visit(href)
    else window.location.assign(href)
  }

  escapeHtml(value) {
    return String(value || "")
      .replaceAll("&", "&amp;")
      .replaceAll("<", "&lt;")
      .replaceAll(">", "&gt;")
      .replaceAll('"', "&quot;")
      .replaceAll("'", "&#39;")
  }

  async fetchGeoJSON(url) {
    if (!this.geoJSONCache[url]) {
      this.geoJSONCache[url] = this.fetchGeoJSONWithRetry(url).then((data) => {
        this.geoJSONDataByUrl[url] = data
        return data
      }).catch((error) => {
        delete this.geoJSONCache[url]
        throw error
      })
    }

    return this.geoJSONCache[url]
  }

  // Network errors and 5xx are retried; a 404 is a real missing file.
  async fetchGeoJSONWithRetry(url) {
    for (let attempt = 0; ; attempt += 1) {
      let response = null
      try {
        // no-cache: avoid sticky browser-cached 404s after bus_reorganize path moves
        response = await fetch(url, { cache: "no-cache" })
      } catch (error) {
        if (attempt >= GEOJSON_FETCH_RETRIES) throw error
      }
      if (response?.ok) return await response.json()
      if (response && (response.status < 500 || attempt >= GEOJSON_FETCH_RETRIES)) {
        throw new Error(`Failed to load ${url} (${response.status})`)
      }
      await new Promise((resolve) => setTimeout(resolve, GEOJSON_RETRY_BASE_MS * 2 ** attempt))
    }
  }

  // ─── Vehicle layer ───────────────────────────────────────────────────────────

  syncSimulationFromScrubber() {
    const scrubberEl = document.querySelector("[data-controller~='time-scrubber']")
    const scrubber = scrubberEl
      ? this.application.getControllerForElementAndIdentifier(scrubberEl, "time-scrubber")
      : null

    if (scrubber?.at instanceof Date && !Number.isNaN(scrubber.at.getTime())) {
      this.simulationAt = scrubber.at.toISOString()
      this.simulationPlaying = Boolean(scrubber.playing)
      if (Number.isFinite(scrubber.playSpeed)) this.simulationSpeed = scrubber.playSpeed
    } else if (!this.simulationAt) {
      this.simulationAt = new Date().toISOString()
    }

    this.scheduleVehicleRefresh()
  }

  handleSimulationTime(event) {
    const at = event.detail?.at
    if (!at) return

    this.simulationAt = at
    if (typeof event.detail?.playing === "boolean") this.simulationPlaying = event.detail.playing
    if (Number.isFinite(event.detail?.speed)) this.simulationSpeed = event.detail.speed
    this.vehicleRefreshImmediate = Boolean(event.detail?.immediate) && !this.simulationPlaying

    if (this.simulationPlaying) {
      // One rAF loop owns marker + camera updates (railisland tick). Don't also
      // interpolate here or follow-cam setView runs twice per frame.
      this.ensureVehicleAnimationLoop()
      if (!this.vehicleRefreshTimer && !this.vehicleRefreshRunning) {
        this.scheduleVehicleRefresh()
      }
      this.scheduleOpenStationBoardRefresh()
      return
    }

    // Scrub / pause: move with the clock immediately from the local snapshot.
    // Live overlay only corrects delay / GPS near wall-clock now.
    this.ensureScheduleSnapshots(this.visibleRouteLayerIds())
    this.refreshLocalFleet()
    this.scheduleVehicleRefresh()
    this.scheduleShareUrlUpdate()
    this.scheduleOpenStationBoardRefresh()
  }

  minutesSinceMidnightFromIso(iso) {
    const date = new Date(iso)
    if (Number.isNaN(date.getTime())) return null

    // Simulation clock is Asia/Taipei (UTC+8, no DST).
    const totalMinutes = (date.getTime() / 60000) + (8 * 60)
    const dayMinutes = ((totalMinutes % 1440) + 1440) % 1440
    return dayMinutes
  }

  ensureVehicleAnimationLoop() {
    if (this.vehicleAnimFrame) return
    if (!this.simulationPlaying) return

    const step = (now) => {
      this.vehicleAnimFrame = null
      if (!this.simulationPlaying) return

      this.pullSimulationTimeFromScrubber()

      // railisland: camera setView every paint is the main follow jank source.
      // Throttle marker + camera to ~30fps; sim clock still advances every rAF.
      const minFrameMs = 33
      if (!this._vehicleDrawAt || now - this._vehicleDrawAt >= minFrameMs) {
        this._vehicleDrawAt = now
        this.refreshLocalFleet({ now })
        if (this.followCameraLocked) this.warmFollowTiles()
      }

      this.vehicleAnimFrame = window.requestAnimationFrame(step)
    }

    this.vehicleAnimFrame = window.requestAnimationFrame(step)
  }

  pullSimulationTimeFromScrubber() {
    const scrubberEl = document.querySelector("[data-controller~='time-scrubber']")
    if (!scrubberEl || !this.application) return

    const scrubber = this.application.getControllerForElementAndIdentifier(scrubberEl, "time-scrubber")
    if (!scrubber?.at) return

    this.simulationAt = scrubber.at.toISOString()
    this.simulationPlaying = Boolean(scrubber.playing)
    if (Number.isFinite(scrubber.playSpeed)) this.simulationSpeed = scrubber.playSpeed
  }

  stopVehicleAnimationLoop() {
    if (this.vehicleAnimFrame) {
      window.cancelAnimationFrame(this.vehicleAnimFrame)
      this.vehicleAnimFrame = null
    }
  }

  advanceVehicleMarkersLocally({ now = performance.now() } = {}) {
    this.refreshLocalFleet({ now })
  }

  refreshLocalFleet({ now = performance.now(), resync = false } = {}) {
    if (!this.simulationAt) return

    const date = this.simulationDateString()
    if (date && date !== this.scheduleDate) {
      this.scheduleSnapshots = {}
      this.scheduleDate = date
      this.ensureScheduleSnapshots(this.vehicleApiRouteIds(this.visibleRouteLayerIds()))
    }

    const vehicles = this.buildLocalVehicles()
    if ((this.map?.getZoom() ?? 0) < VEHICLE_MIN_ZOOM) {
      this.clearVehicleMarkers()
      this.redrawVehicleCanvas([])
      this.notifyVehicleSummary(vehicles, { applied: Object.keys(this.liveOverlayByKey).length > 0 })
      return
    }

    const fleetKey = vehicles.map((vehicle) => String(vehicle.id)).sort().join(",")
    if (resync || fleetKey !== this._localFleetIds) {
      this._localFleetIds = fleetKey
      this.syncVehicleMarkers(vehicles)
    } else {
      this.advanceExistingMarkers(vehicles)
    }

    this.notifyVehicleSummary(vehicles, { applied: Object.keys(this.liveOverlayByKey).length > 0 })
    this.updateFollowCamera()
    this.redrawVehicleCanvas(vehicles)
    if (this.followedVehicleKey) this.syncFollowBar()
  }

  setVehicleMarkerVisible(marker, visible) {
    const el = marker?.getElement?.()
    if (el) el.style.visibility = visible ? "" : "hidden"
    if (typeof marker?.setOpacity === "function") marker.setOpacity(visible ? 1 : 0)
  }

  placeVehicleOnPath(vehicle, atMin) {
    // Live bus / KLRT / aircraft GPS fixes already carry absolute lat/lng — no timetable path.
    if (
      this.isLiveGpsPositionSource(vehicle?.position_source) &&
      Number.isFinite(Number(vehicle.lat)) &&
      Number.isFinite(Number(vehicle.lng))
    ) {
      return true
    }

    const delayMin = (Number(vehicle.delay_seconds) || 0) / 60
    const clock = Number.isFinite(atMin) ? atMin - delayMin : atMin
    const path = Array.isArray(vehicle.path) ? vehicle.path : null
    if (path && path.length >= 2) {
      const placement = this.placementOnStopPath(path, clock, vehicle)
      if (!placement) return false
      this.applyVehiclePlacement(vehicle, placement)
      return true
    }

    const dep = Number(vehicle.motion_departure_minutes ?? vehicle.departure_minutes)
    const arr = Number(vehicle.motion_arrival_minutes ?? vehicle.arrival_minutes)
    if (!Number.isFinite(dep) || !Number.isFinite(arr)) return false

    if (vehicle.status === "stopped") {
      if (!this.withinSegmentMinutes(atMin, dep, arr) && atMin !== dep) return false
      vehicle.progress = 0
      return true
    }

    if (this.withinSegmentMinutes(atMin, dep, arr)) {
      vehicle.progress = this.segmentProgressMinutes(atMin, dep, arr)
      return true
    }

    const agePastArr = this.wrappedMinuteSpan(arr, atMin)
    const ageBeforeDep = this.wrappedMinuteSpan(atMin, dep)
    if (agePastArr <= ageBeforeDep && agePastArr < 30) {
      vehicle.progress = 1
      return true
    }

    return ageBeforeDep < 2
  }

  placementOnStopPath(path, atMin, vehicle = null) {
    for (let i = 0; i < path.length; i += 1) {
      const stop = path[i]
      const arrival = Number(stop.a)
      const departure = Number(stop.d)
      if (!Number.isFinite(arrival) || !Number.isFinite(departure)) continue

      if (arrival <= departure && atMin >= arrival && atMin < departure) {
        const next = path[i + 1] || stop
        return {
          fromRef: stop.r,
          toRef: next.r,
          fromName: stop.n,
          toName: next.n,
          progress: 0,
          stopped: true,
          departure: arrival,
          arrival: departure,
          motionDeparture: arrival,
          motionArrival: departure
        }
      }

      const next = path[i + 1]
      if (!next) continue

      const nextArrival = Number(next.a)
      if (!Number.isFinite(nextArrival)) continue
      if (!this.withinSegmentMinutes(atMin, departure, nextArrival)) continue

      return this.movingPlacementOnStopPath(path, i, atMin, vehicle)
    }

    return null
  }

  // Through stops (`t`) are only pass times: ease once over the span between
  // real halts, then map the eased clock back onto the sub-segment it lands in.
  movingPlacementOnStopPath(path, index, atMin, vehicle) {
    let spanStart = index
    while (spanStart > 0 && path[spanStart].t) spanStart -= 1
    let spanEnd = index + 1
    while (spanEnd < path.length - 1 && path[spanEnd].t) spanEnd += 1

    const spanDeparture = Number(path[spanStart].d)
    const spanArrival = Number(path[spanEnd].a)
    const spanMinutes = this.wrappedMinuteSpan(spanDeparture, spanArrival)
    const linear = this.segmentProgressMinutes(atMin, spanDeparture, spanArrival)
    const easedOffset = this.easedHopProgress(linear, vehicle) * spanMinutes

    let hop = index
    let hopProgress = this.segmentProgressMinutes(atMin, Number(path[index].d), Number(path[index + 1].a))
    if (spanMinutes > 0 && (spanStart !== index || spanEnd !== index + 1)) {
      for (let j = spanStart; j < spanEnd; j += 1) {
        const startOffset = this.wrappedMinuteSpan(spanDeparture, Number(path[j].d))
        const endOffset = j + 1 === spanEnd ? spanMinutes : this.wrappedMinuteSpan(spanDeparture, Number(path[j + 1].a))
        if (easedOffset <= endOffset || j + 1 === spanEnd) {
          hop = j
          const width = endOffset - startOffset
          hopProgress = width > 0 ? Math.max(0, Math.min(1, (easedOffset - startOffset) / width)) : 1
          break
        }
      }
    } else {
      hopProgress = spanMinutes > 0 ? easedOffset / spanMinutes : hopProgress
    }

    const stop = path[hop]
    const next = path[hop + 1]
    return {
      fromRef: stop.r,
      toRef: next.r,
      fromName: stop.n,
      toName: next.n,
      spanFromRef: path[spanStart].r,
      spanToRef: path[spanEnd].r,
      progress: hopProgress,
      linear,
      stopped: false,
      departure: Number(stop.d),
      arrival: Number(next.a),
      motionDeparture: spanDeparture,
      motionArrival: spanArrival
    }
  }

  applyVehiclePlacement(vehicle, placement) {
    vehicle.from_station_ref = placement.fromRef
    vehicle.to_station_ref = placement.toRef
    if (placement.fromName) vehicle.from_station_name = placement.fromName
    if (placement.toName) vehicle.to_station_name = placement.toName
    vehicle.progress = placement.progress
    const delay = Number(vehicle.delay_seconds) || 0
    vehicle.status = placement.stopped ? "stopped" : (delay > 120 ? "delayed" : "on_time")
    vehicle.departure_minutes = placement.departure
    vehicle.arrival_minutes = placement.arrival
    vehicle.motion_departure_minutes = placement.motionDeparture
    vehicle.motion_arrival_minutes = placement.motionArrival
    vehicle.linear_progress = placement.linear ?? placement.progress
    const hop = placement.stopped ? null : this.hopChainageFor(vehicle.route_id, placement.fromRef, placement.toRef)
    if (hop) {
      vehicle.from_km = hop.fromKm
      vehicle.to_km = hop.toKm
    } else {
      delete vehicle.from_km
      delete vehicle.to_km
    }
    const span = placement.spanFromRef
      ? this.hopChainageFor(vehicle.route_id, placement.spanFromRef, placement.spanToRef)
      : null
    if (span) vehicle.span_km = Math.abs(span.toKm - span.fromKm)
    else delete vehicle.span_km

    const fromCoord = this.stationCoordForRef(placement.fromRef, vehicle.route_id)
    const toCoord = this.stationCoordForRef(placement.toRef, vehicle.route_id)
    if (fromCoord) {
      vehicle.from_lat = fromCoord[0]
      vehicle.from_lng = fromCoord[1]
    } else {
      delete vehicle.from_lat
      delete vehicle.from_lng
    }
    if (toCoord) {
      vehicle.to_lat = toCoord[0]
      vehicle.to_lng = toCoord[1]
    } else {
      delete vehicle.to_lat
      delete vehicle.to_lng
    }
  }

  handleSimulationSpeed(event) {
    if (typeof event.detail?.playing === "boolean") {
      this.simulationPlaying = event.detail.playing
      if (!this.simulationPlaying) this.stopVehicleAnimationLoop()
      else this.ensureVehicleAnimationLoop()
    }
    if (Number.isFinite(event.detail?.speed)) this.simulationSpeed = event.detail.speed
  }

  vehicleRefreshDebounceMs() {
    const base = this.baseVehicleRefreshDebounceMs()
    if (this.vehicleRefreshImmediate || !(this.liveStaleUntil > Date.now())) return base
    return Math.max(base, LIVE_STALE_REFRESH_MS)
  }

  baseVehicleRefreshDebounceMs() {
    // Snapshot owns motion when trips have a 2+ stop path (TRA/HSR).
    // Metro station boards are 1-stop rows, so those routes keep asking the server.
    if (this.needsServerFleet(this.visibleRouteLayerIds())) {
      if (this.simulationPlaying) return 900
      if (this.vehicleRefreshImmediate) return 800
      return 700
    }
    if (!this.isNearLiveClock()) return 8000
    if (this.simulationPlaying) return 900
    if (this.vehicleRefreshImmediate) return 800
    return 700
  }

  scheduleVehicleRefresh() {
    if (this.booting) return
    if (this.vehicleRefreshTimer) clearTimeout(this.vehicleRefreshTimer)
    this.vehicleRefreshTimer = setTimeout(() => {
      this.vehicleRefreshTimer = null
      this.vehicleRefreshImmediate = false
      if (document.hidden) {
        this.vehicleRefreshPausedHidden = true
        return
      }
      this.refreshVehicles()
    }, this.vehicleRefreshDebounceMs())
  }

  handleVisibilityChange() {
    if (document.hidden) return
    if (this.vehicleRefreshPausedHidden) {
      this.vehicleRefreshPausedHidden = false
      this.vehicleRefreshImmediate = true
      this.scheduleVehicleRefresh()
    }
    if (Date.now() - (this.alertsLoadedAt || 0) >= ALERT_REFRESH_MS) this.loadAlerts()
  }

  async refreshVehicles() {
    if (!this.mapReady || !this.map || !this.simulationAt) return

    if (this.vehicleRefreshRunning) {
      this.vehicleRefreshQueued = true
      return
    }

    this.vehicleRefreshRunning = true
    try {
      do {
        this.vehicleRefreshQueued = false
        await this.fetchAndSyncVehicles()
      } while (this.vehicleRefreshQueued)
    } finally {
      this.vehicleRefreshRunning = false
    }
  }

  async fetchAndSyncVehicles() {
    const routeIds = this.visibleRouteLayerIds()

    if (routeIds.length === 0) {
      this.clearVehicleMarkers()
      this.redrawVehicleCanvas([])
      this.notifyVehicleSummary([])
      return
    }

    const scheduleIds = this.vehicleApiRouteIds(routeIds)
    await this.ensureScheduleSnapshots(scheduleIds)
    this.refreshLocalFleet()

    const nearLive = this.isNearLiveClock()
    const serverRouteIds = nearLive
      ? scheduleIds
      : scheduleIds.filter((id) => !this.snapshotHasTrips(id))

    if (!nearLive && serverRouteIds.length === 0) {
      this.liveOverlayByKey = {}
      this.serverVehicles = []
      return
    }

    await this.fetchServerVehiclesInChunks(serverRouteIds, { nearLive, incremental: false })
  }

  async fetchServerVehiclesInChunks(routeIds, { nearLive = false, incremental = false } = {}) {
    const chunks = this.chunkList(routeIds, SCHEDULE_FETCH_CHUNK)
    if (chunks.length === 0) return

    const requestSeq = ++this.vehicleRequestSeq
    let collected = incremental ? (this.serverVehicles || []).slice() : []
    let liveApplied = false

    for (const chunk of chunks) {
      const data = await this.fetchVehiclesPayload(chunk)
      if (data == null) return
      if (requestSeq !== this.vehicleRequestSeq) {
        this.vehicleRefreshQueued = true
        return
      }

      const incoming = data.vehicles || []
      if (incremental) {
        this.mergeServerVehicles(incoming, chunk)
        collected = this.serverVehicles
      } else {
        collected = collected.concat(incoming)
      }
      if (data.live?.applied) liveApplied = true
      if (data.live?.stale) this.liveStaleUntil = Date.now() + LIVE_STALE_BACKOFF_MS

      if (incremental) {
        if (nearLive) this.mergeLiveOverlay(collected, { applied: liveApplied })
        this.refreshLocalFleet({ resync: true })
        await this.yieldToPaint()
      }
    }

    this.serverVehicles = collected
    if (nearLive) this.mergeLiveOverlay(collected, { applied: liveApplied })
    else if (!incremental) this.liveOverlayByKey = {}
    this.refreshLocalFleet({ resync: true })

    if (this.simulationPlaying && (nearLive || routeIds.length > 0) && !this.vehicleRefreshTimer && !this.vehicleRefreshQueued) {
      this.scheduleVehicleRefresh()
    }
  }

  async fetchVehiclesPayload(routeIds) {
    const requestAt = this.simulationAt
    if (!requestAt || routeIds.length === 0) return { vehicles: [], live: {} }

    const params = new URLSearchParams({ at: requestAt })
    routeIds.forEach((id) => params.append("route_ids[]", id))

    if (this.vehicleFetchController) this.vehicleFetchController.abort()
    this.vehicleFetchController = new AbortController()
    const { signal } = this.vehicleFetchController

    try {
      const response = await fetch(`/api/vehicles?${params}`, { signal })
      if (!response.ok) {
        console.warn("vehicles fetch HTTP", response.status)
        return { vehicles: [], live: {} }
      }
      return await response.json()
    } catch (error) {
      if (error?.name === "AbortError") return null
      console.warn("vehicles fetch failed", error)
      return { vehicles: [], live: {} }
    }
  }

  mergeServerVehicles(incoming, routeIds) {
    const drop = new Set(routeIds)
    const kept = (this.serverVehicles || []).filter((vehicle) => !drop.has(vehicle.route_id))
    this.serverVehicles = kept.concat(incoming || [])
  }

  chunkList(items, size) {
    const chunks = []
    const list = Array.from(items || [])
    for (let index = 0; index < list.length; index += size) {
      chunks.push(list.slice(index, index + size))
    }
    return chunks
  }

  systemBootName(systemId) {
    const label = this.t(`boot.system_${systemId}`)
    if (label && !label.startsWith("boot.")) return label
    const route = (this.routesManifest[systemId] || [])[0]
    return this.routeDisplayName(route) || systemId
  }

  yieldToPaint() {
    return new Promise((resolve) => {
      requestAnimationFrame(() => resolve())
    })
  }

  snapshotHasTrips(routeId) {
    return (this.scheduleSnapshots[routeId]?.trips?.length || 0) > 0
  }

  needsServerFleet(routeIds) {
    return routeIds.some((id) => !this.snapshotHasTrips(id))
  }

  syncVehicleMarkers(vehicles) {
    const nextIds = new Set()
    const softToId = {}
    vehicles.forEach((vehicle) => {
      const soft = String(vehicle.soft_id || vehicle.id || "")
      if (soft) softToId[soft] = String(vehicle.id || soft)
    })

    // Re-key existing markers when a hop rolls forward with the same soft_id.
    Object.entries(this.vehicleMarkersById).forEach(([id, marker]) => {
      const soft = String(marker._vehicleData?.soft_id || "")
      const nextId = softToId[soft]
      if (nextId && nextId !== id && !this.vehicleMarkersById[nextId]) {
        this.vehicleMarkersById[nextId] = marker
        delete this.vehicleMarkersById[id]
        marker._markerId = nextId
      }
    })

    const claimedMarkerIds = new Set()

    vehicles.forEach((vehicle) => {
      const id = String(vehicle.id || "")
      if (!id) return

      const onPath = this.applySimulationProgress(vehicle)
      const latlng = this.interpolateVehiclePosition(vehicle)
      if (!latlng) return

      nextIds.add(id)
      let existing = this.vehicleMarkersById[id]

      // Smooth handoff across metro station hops: reuse a nearby same-line marker.
      if (!existing) {
        existing = this.findHandoffMarker(vehicle, latlng, claimedMarkerIds)
        if (existing) {
          const oldId = existing._markerId
          if (oldId && this.vehicleMarkersById[oldId] === existing) {
            delete this.vehicleMarkersById[oldId]
          }
          this.vehicleMarkersById[id] = existing
          existing._markerId = id
        }
      }

      if (existing) {
        claimedMarkerIds.add(id)
        existing.setLatLng(latlng)
        existing._vehicleData = vehicle
        if (!this.vehicleCanvas) existing.setIcon(this.vehicleIconFor(vehicle, latlng))
        this.setVehicleMarkerVisible(existing, onPath !== false)
        if (this.followedMarker === existing) {
          this.followedVehicleKey = this.vehicleFollowKey(vehicle) || this.followedVehicleKey
          this.followedSoftId = String(vehicle.soft_id || this.followedSoftId || "") || null
          this.followLastLatLng = latlng
        }
        return
      }

      const marker = this.createVehicleMarker(vehicle, latlng)
      marker._markerId = id
      this.vehicleMarkersById[id] = marker
      // Canvas mode draws every train in one layer; markers stay off-map as
      // data holders for follow/popup so hundreds of DOM nodes never move per frame.
      if (!this.vehicleCanvas) this.vehicleGroup.addLayer(marker)
      this.setVehicleMarkerVisible(marker, onPath !== false)
      claimedMarkerIds.add(id)
    })

    Object.keys(this.vehicleMarkersById).forEach((id) => {
      if (nextIds.has(id)) return

      const marker = this.vehicleMarkersById[id]
      this.vehicleGroup.removeLayer(marker)
      delete this.vehicleMarkersById[id]
    })

    this.refreshFollowedMarkerStyles()
    this.tryAdoptPendingFollowVehicle()
    this.updateFollowCamera({ fromSync: true })
  }

  findHandoffMarker(vehicle, latlng, claimedMarkerIds) {
    const routeId = vehicle.route_id
    const direction = vehicle.direction
    const destination = vehicle.destination_name
    const soft = String(vehicle.soft_id || "")
    let softMatch = null
    let followedMatch = null
    let followedDistance = Infinity
    let nearMatch = null
    let nearDistance = 120

    Object.entries(this.vehicleMarkersById).forEach(([id, marker]) => {
      if (claimedMarkerIds.has(id)) return
      const data = marker._vehicleData
      if (!data) return
      if (data.route_id !== routeId || data.direction !== direction) return
      if (destination && data.destination_name && data.destination_name !== destination) return

      const distance = marker.getLatLng().distanceTo(latlng)
      const markerSoft = String(data.soft_id || "")

      if (soft && markerSoft && soft === markerSoft) {
        softMatch = marker
        return
      }

      // Keep the followed marker glued to its train across metro hops.
      if (this.followedMarker && marker === this.followedMarker && distance < 450) {
        if (distance < followedDistance) {
          followedDistance = distance
          followedMatch = marker
        }
        return
      }

      // Generic proximity handoff — never steal the followed marker for another train.
      if (this.followedMarker && marker === this.followedMarker) return
      if (distance < nearDistance) {
        nearDistance = distance
        nearMatch = marker
      }
    })

    return softMatch || followedMatch || nearMatch
  }

  applySimulationProgress(vehicle) {
    const atMin = this.minutesSinceMidnightFromIso(this.simulationAt)
    if (!Number.isFinite(atMin)) return true

    return this.placeVehicleOnPath(vehicle, atMin)
  }

  withinSegmentMinutes(minutes, a, b) {
    if (a <= b) return minutes >= a && minutes <= b
    return minutes >= a || minutes <= b
  }

  wrappedMinuteSpan(from, to) {
    const delta = ((to - from) % 1440 + 1440) % 1440
    return delta
  }

  segmentProgressMinutes(minutes, a, b) {
    if (a === b) return 0

    let segmentLen
    let offset
    if (a <= b) {
      segmentLen = b - a
      offset = minutes - a
    } else {
      segmentLen = (1440 - a) + b
      offset = minutes >= a ? (minutes - a) : (1440 - a + minutes)
    }

    if (segmentLen <= 0) return 0
    return Math.max(0, Math.min(1, offset / segmentLen))
  }

  clearVehicleMarkers() {
    if (this.vehicleGroup) this.vehicleGroup.clearLayers()
    this.vehicleMarkersById = {}
    this._localFleetIds = null
    if (this.followedVehicleKey) {
      // Markers vanish here on zoom-out or layer clears, not when a ride ends.
      if (!this.followHandoffPending()) this.followMissed = true
      this.syncFollowBar()
    }
  }

  createVehicleMarker(vehicle, latlng) {
    const L = window.L
    const marker = L.marker(latlng, {
      icon: this.vehicleIconFor(vehicle, latlng),
      pane: "vehicles",
      interactive: !this.vehicleCanvas,
      zIndexOffset: 800
    })
    marker._vehicleData = vehicle
    marker.bindPopup(() => this.vehiclePopupHtml(marker._vehicleData || vehicle), { maxWidth: 280 })
    marker.on("popupopen", () => this.bindVehiclePopupActions(marker))
    return marker
  }

  bindVehiclePopupActions(marker) {
    const root = marker.getPopup()?.getElement()
    if (!root) return

    const followBtn = root.querySelector("[data-vehicle-follow]")
    if (followBtn && !followBtn._bound) {
      followBtn._bound = true
      followBtn.addEventListener("click", (event) => {
        event.preventDefault()
        event.stopPropagation()
        this.startFollowingVehicle(marker._vehicleData, marker)
        marker.closePopup()
      })
    }

    const stopBtn = root.querySelector("[data-vehicle-unfollow]")
    if (stopBtn && !stopBtn._bound) {
      stopBtn._bound = true
      stopBtn.addEventListener("click", (event) => {
        event.preventDefault()
        event.stopPropagation()
        this.stopFollowingVehicle()
        marker.closePopup()
      })
    }
  }

  vehicleStationLabel(vehicle, side) {
    const named = String(vehicle?.[`${side}_station_name`] || "").trim()
    if (this.isDisplayableStationName(named)) return named

    const ref = vehicle?.[`${side}_station_ref`]
    const resolved = this.stationNameForRef(ref, vehicle?.route_id)
    if (resolved) return resolved

    const raw = String(ref || "").trim()
    return this.isDisplayableStationName(raw) ? raw : "—"
  }

  stationNameForRef(ref, routeId) {
    if (!ref) return null

    const names = this.stationNameByKey || {}
    const tokens = [
      ...this.coordinateIndexRefs(routeId, ref),
      ...this.transferStationRefs(ref),
      ref
    ].filter(Boolean)

    for (const token of tokens) {
      if (routeId) {
        const direct = names[this.stationKey(routeId, token)]
        if (this.isDisplayableStationName(direct)) return direct
      }

      const suffix = `:${token}`
      const match = Object.entries(names).find(([ key, name ]) => (
        key.endsWith(suffix) && this.isDisplayableStationName(name)
      ))
      if (match) return match[1]
    }

    return null
  }

  vehicleFollowKey(vehicle) {
    if (!vehicle) return null
    // Prefer hard id for TRA/HSR trips; metro soft_id changes every hop so it is
    // only a hint — follow pins the marker object instead.
    return String(vehicle.id || vehicle.soft_id || "").trim() || null
  }

  isFollowingVehicle(vehicle) {
    if (!vehicle || !this.followedVehicleKey) return false
    if (this.followedMarker?._vehicleData === vehicle) return true
    if (String(vehicle.id || "") === this.followedVehicleKey) return true
    if (this.followedSoftId && String(vehicle.soft_id || "") === this.followedSoftId) return true
    return (
      this.followedRouteId === vehicle.route_id &&
      this.followedDirection === vehicle.direction &&
      this.followedDestination === vehicle.destination_name &&
      this.followedTrainNumber &&
      String(vehicle.train_number || "") === String(this.followedTrainNumber)
    )
  }

  startFollowingVehicle(vehicle, marker = null) {
    const key = this.vehicleFollowKey(vehicle)
    if (!key) return

    this.completeRide()
    this.clearFollowHandoffState()
    this.followedMarker = marker || Object.values(this.vehicleMarkersById).find((item) => (
      item._vehicleData === vehicle || this.vehicleFollowKey(item._vehicleData) === key
    )) || null
    this.followedVehicleKey = key
    this.followedSoftId = String(vehicle.soft_id || "") || null
    this.followedTrainNumber = vehicle.train_number ? String(vehicle.train_number) : null
    this.followedRouteId = vehicle.route_id || null
    this.followedDirection = vehicle.direction || null
    this.followedDestination = vehicle.destination_name || null
    this.followCameraLocked = true
    this.followMissed = false
    this.followedLabel = this.vehicleLabel(vehicle)
    this.followedColor = this.normalizeHexColor(vehicle.color) || "#64748b"
    this.followLastLatLng = this.followedMarker?.getLatLng() || null

    this.refreshFollowedMarkerStyles()
    this.syncFollowBar()
    this.centerOnFollowedVehicle({ force: true, zoom: true })
    this.ensureScrubberPlaying()
    this.scheduleShareUrlUpdate()
  }

  stopFollowingVehicle({ silent = false } = {}) {
    this.rideTracker = null
    this.followedMarker = null
    this.followedVehicleKey = null
    this.followedSoftId = null
    this.followedTrainNumber = null
    this.followedRouteId = null
    this.followedDirection = null
    this.followedDestination = null
    this.followLastLatLng = null
    this.followCameraLocked = false
    this.followMissed = false
    this.followedLabel = null
    this.followedColor = null
    this.clearFollowHandoffState()
    this.refreshFollowedMarkerStyles()
    if (!silent) this.syncFollowBar()
    else if (this.followBarEl) this.followBarEl.hidden = true
    this.scheduleShareUrlUpdate()
  }

  clearFollowHandoffState() {
    this.followHandoff = null
    this.followHandoffKey = null
    this.followHandoffDecision = null
    this.pendingFollowTripId = null
    this.pendingFollowTrainNumber = null
    this.pendingFollowRouteId = null
    this.pendingFollowDestination = null
    this.pendingFollowMinutes = null
  }

  followHandoffPending() {
    if (this.pendingFollowTrainNumber) return true
    return Boolean(this.followHandoff?.train_number) && this.followHandoffDecision !== "no"
  }

  ensureScrubberPlaying() {
    const scrubberEl = document.querySelector("[data-controller~='time-scrubber']")
    if (!scrubberEl || !this.application) return

    const scrubber = this.application.getControllerForElementAndIdentifier(scrubberEl, "time-scrubber")
    if (!scrubber) return
    if (!scrubber.playing) scrubber.startPlayback()
  }

  findFollowedMarker() {
    if (!this.followedVehicleKey && !this.followedMarker) return null

    // 1) Pinned marker object still on the map.
    if (this.followedMarker) {
      const stillMounted = Object.values(this.vehicleMarkersById).includes(this.followedMarker)
      if (stillMounted) {
        const data = this.followedMarker._vehicleData
        if (data) {
          this.followedVehicleKey = this.vehicleFollowKey(data) || this.followedVehicleKey
          this.followedSoftId = String(data.soft_id || this.followedSoftId || "") || null
          this.followLastLatLng = this.followedMarker.getLatLng()
        }
        return this.followedMarker
      }
      this.followedMarker = null
    }

    // 2) Exact hard id.
    if (this.followedVehicleKey && this.vehicleMarkersById[this.followedVehicleKey]) {
      this.followedMarker = this.vehicleMarkersById[this.followedVehicleKey]
      return this.followedMarker
    }

    // 3) Soft id / train number identity.
    const match = Object.values(this.vehicleMarkersById).find((marker) => (
      this.isFollowingVehicle(marker._vehicleData)
    ))
    if (match) {
      this.followedMarker = match
      this.followLastLatLng = match.getLatLng()
      return match
    }

    // 4) Nearest same-line candidate near last known position (metro hop recovery).
    if (!this.followLastLatLng || !this.followedRouteId) return null

    let best = null
    let bestDistance = 500
    Object.values(this.vehicleMarkersById).forEach((marker) => {
      const data = marker._vehicleData
      if (!data) return
      if (data.route_id !== this.followedRouteId) return
      if (this.followedDirection && data.direction !== this.followedDirection) return
      if (this.followedDestination && data.destination_name && data.destination_name !== this.followedDestination) return
      const distance = marker.getLatLng().distanceTo(this.followLastLatLng)
      if (distance < bestDistance) {
        bestDistance = distance
        best = marker
      }
    })

    if (best) {
      this.followedMarker = best
      this.followedVehicleKey = this.vehicleFollowKey(best._vehicleData) || this.followedVehicleKey
      this.followedSoftId = String(best._vehicleData?.soft_id || this.followedSoftId || "") || null
      this.followLastLatLng = best.getLatLng()
    }
    return best
  }

  refreshFollowedMarkerStyles() {
    Object.values(this.vehicleMarkersById).forEach((marker) => {
      const following = this.followedMarker
        ? marker === this.followedMarker
        : this.isFollowingVehicle(marker._vehicleData)
      const el = marker.getElement()
      el?.classList.toggle("vehicle-marker--following", following)
      marker.setZIndexOffset(following ? 1200 : 800)
    })
  }

  updateFollowCamera({ fromSync = false } = {}) {
    if (!this.followedVehicleKey && !this.followedMarker) return

    const marker = this.findFollowedMarker()
    if (!marker) {
      if (fromSync) this.completeRide()
      if (this.followHandoffPending()) {
        if (fromSync) this.syncFollowBar()
        return
      }
      if (fromSync && !this.followMissed) {
        this.followMissed = true
        this.syncFollowBar()
      }
      return
    }

    this.trackRideProgress(marker._vehicleData)
    this.maybeArmFollowHandoff(marker._vehicleData)

    if (this.followMissed) {
      this.followMissed = false
      this.syncFollowBar()
    } else if (fromSync) {
      this.syncFollowBar()
    }

    if (this.followCameraLocked && !this.updateGroupView()) this.centerOnFollowedVehicle()
  }

  trackRideProgress(vehicle) {
    if (!vehicle || !this.followedVehicleKey) return
    const key = String(vehicle.id || vehicle.soft_id || "")
    const trainNumber = String(vehicle.train_number || "")
    const tracker = this.rideTracker
    const sameRide = tracker && (
      tracker.key === key ||
      (trainNumber && tracker.train_number === trainNumber && tracker.route_id === vehicle.route_id)
    )
    if (!sameRide) {
      if (tracker) this.completeRide()
      this.rideTracker = {
        key,
        route_id: vehicle.route_id,
        train_number: trainNumber || null,
        label: this.vehicleLabel(vehicle),
        destination_name: vehicle.destination_name || null,
        startKm: null,
        lastKm: null,
        reachedTerminal: false
      }
    }

    const ride = this.rideTracker
    const km = this.followJourneyKm(vehicle)
    if (Number.isFinite(km)) {
      if (!Number.isFinite(ride.startKm)) ride.startKm = km
      ride.lastKm = km
    }
    const path = Array.isArray(vehicle.path) ? vehicle.path : []
    const terminal = path[path.length - 1]?.r
    ride.reachedTerminal = Boolean(terminal) &&
      (vehicle.to_station_ref === terminal || vehicle.from_station_ref === terminal)
  }

  // Only a ride followed until its terminal earns a stamp, carrying the distance actually ridden.
  completeRide() {
    const ride = this.rideTracker
    this.rideTracker = null
    if (!ride?.reachedTerminal) return null
    if (!Number.isFinite(ride.startKm) || !Number.isFinite(ride.lastKm)) return null
    const km = Math.abs(ride.lastKm - ride.startKm)
    if (km < RIDE_STAMP_MIN_KM) return null
    return this.recordRideStamp({ ...ride, km })
  }

  updateGroupView({ force = false } = {}) {
    if (!this.groupView || !this.map || !this.followedVehicleKey) return false
    const now = performance.now()
    if (!force && now - this._groupViewAt < GROUP_VIEW_REFRESH_MS) return true

    const routeId = this.followedRouteId
    const latlngs = Object.values(this.vehicleMarkersById)
      .filter((marker) => !routeId || marker._vehicleData?.route_id === routeId)
      .map((marker) => marker.getLatLng())
      .filter(Boolean)
    if (latlngs.length < 2) return false

    this._groupViewAt = now
    const bounds = window.L.latLngBounds(latlngs).pad(0.15)
    const zoom = Math.max(VEHICLE_MIN_ZOOM, Math.min(GROUP_VIEW_MAX_ZOOM, this.map.getBoundsZoom(bounds)))
    this._autoPan = true
    this.ignoreMapViewEvents = true
    try {
      this.map.setView(bounds.getCenter(), zoom, { animate: false })
    } finally {
      this.ignoreMapViewEvents = false
      this._autoPan = false
    }
    return true
  }

  toggleGroupView() {
    this.groupView = !this.groupView
    this._groupViewAt = 0
    if (this.groupView) {
      this.followCameraLocked = true
      if (!this.updateGroupView({ force: true })) this.centerOnFollowedVehicle({ force: true })
    } else {
      this.centerOnFollowedVehicle({ force: true, zoom: true })
    }
    this.syncFollowBar()
  }

  centerOnFollowedVehicle({ force = false, zoom = false } = {}) {
    if (!this.map) return
    const marker = this.findFollowedMarker()
    if (!marker) return

    const latlng = marker.getLatLng()
    if (!latlng) return
    this.followLastLatLng = latlng

    const targetZoom = zoom
      ? Math.max(this.map.getZoom() ?? 0, VEHICLE_TAG_ZOOM)
      : this.map.getZoom()

    // Match railisland recenterTo: skip setView when already centered (dwell/pause).
    // Repeated setView(animate:false) is their documented follow jank source.
    if (!force && !zoom && this.followCameraAlreadyCentered(latlng, targetZoom)) return

    this._autoPan = true
    this.ignoreMapViewEvents = true
    try {
      this.map.setView(latlng, targetZoom, { animate: false })
    } finally {
      this.ignoreMapViewEvents = false
      this._autoPan = false
    }
  }

  followCameraAlreadyCentered(latlng, zoom) {
    if (!this.map) return false
    const currentZoom = this.map.getZoom()
    if (Number.isFinite(zoom) && Number.isFinite(currentZoom) && Math.abs(currentZoom - zoom) > 0.01) {
      return false
    }

    const current = this.map.getCenter()
    if (!current) return false

    return Math.abs(current.lat - latlng.lat) < 1e-6 && Math.abs(current.lng - latlng.lng) < 1e-6
  }

  moveVehicleMarker(marker, latlng) {
    if (!marker || !latlng) return
    const current = marker.getLatLng()
    if (current && current.distanceTo(latlng) < 0.4) return
    marker.setLatLng(latlng)
  }

  ensureFollowBar() {
    if (this.followBarEl) return

    const el = document.createElement("div")
    el.className = "vehicle-follow-bar"
    el.hidden = true
    el.innerHTML = `
      <div class="vehicle-follow-bar__row">
        <span class="vehicle-follow-bar__dot" aria-hidden="true"></span>
        <div class="vehicle-follow-bar__copy">
          <strong class="vehicle-follow-bar__title"></strong>
          <span class="vehicle-follow-bar__meta"></span>
        </div>
        <button type="button" class="vehicle-follow-bar__btn vehicle-follow-bar__recenter" hidden></button>
        <button type="button" class="vehicle-follow-bar__btn vehicle-follow-bar__group"></button>
        <button type="button" class="vehicle-follow-bar__btn vehicle-follow-bar__stop"></button>
      </div>
      <div class="vehicle-follow-bar__handoff" hidden>
        <p class="vehicle-follow-bar__handoff-msg"></p>
        <div class="vehicle-follow-bar__handoff-actions">
          <button type="button" class="vehicle-follow-bar__btn vehicle-follow-bar__handoff-yes" data-follow-handoff="yes"></button>
          <button type="button" class="vehicle-follow-bar__btn vehicle-follow-bar__handoff-no" data-follow-handoff="no"></button>
        </div>
      </div>
    `
    const host = this.hasMapTarget
      ? (this.mapTarget.parentElement || this.mapTarget)
      : this.element
    host.appendChild(el)
    this.followBarEl = el

    el.querySelector(".vehicle-follow-bar__stop")?.addEventListener("click", () => {
      this.stopFollowingVehicle()
    })
    el.querySelector(".vehicle-follow-bar__group")?.addEventListener("click", () => {
      this.toggleGroupView()
    })
    el.querySelector(".vehicle-follow-bar__recenter")?.addEventListener("click", () => {
      this.followCameraLocked = true
      this.followMissed = false
      this.centerOnFollowedVehicle({ force: true, zoom: true })
      this.syncFollowBar()
    })
    el.querySelector("[data-follow-handoff='yes']")?.addEventListener("click", () => {
      this.acceptFollowHandoff()
    })
    el.querySelector("[data-follow-handoff='no']")?.addEventListener("click", () => {
      this.rejectFollowHandoff()
    })
  }

  syncFollowBar() {
    this.ensureFollowBar()
    const el = this.followBarEl
    if (!el) return

    if (!this.followedVehicleKey) {
      el.hidden = true
      return
    }

    el.hidden = false
    el.classList.toggle("vehicle-follow-bar--miss", Boolean(this.followMissed) && !this.followHandoffPending())
    el.classList.toggle("vehicle-follow-bar--unlocked", !this.followCameraLocked && !this.followMissed)

    const marker = this.findFollowedMarker()
    const vehicle = marker?._vehicleData
    if (vehicle) this.maybeArmFollowHandoff(vehicle)
    const title = vehicle ? this.vehicleLabel(vehicle) : (this.followedLabel || this.t("time_scrubber.follow_train"))
    const color = this.normalizeHexColor(vehicle?.color || this.followedColor) || "#64748b"

    const titleEl = el.querySelector(".vehicle-follow-bar__title")
    const metaEl = el.querySelector(".vehicle-follow-bar__meta")
    const dotEl = el.querySelector(".vehicle-follow-bar__dot")
    const recenterBtn = el.querySelector(".vehicle-follow-bar__recenter")
    const stopBtn = el.querySelector(".vehicle-follow-bar__stop")
    const handoffEl = el.querySelector(".vehicle-follow-bar__handoff")
    const handoffMsg = el.querySelector(".vehicle-follow-bar__handoff-msg")
    const handoffYes = el.querySelector("[data-follow-handoff='yes']")
    const handoffNo = el.querySelector("[data-follow-handoff='no']")
    const showHandoff = Boolean(this.followHandoff?.train_number) && !this.followHandoffDecision

    el.classList.toggle("vehicle-follow-bar--handoff", showHandoff || Boolean(this.pendingFollowTrainNumber))

    if (titleEl) titleEl.textContent = title
    if (dotEl) dotEl.style.background = color
    if (stopBtn) stopBtn.textContent = this.t("time_scrubber.unfollow")
    const groupBtn = el.querySelector(".vehicle-follow-bar__group")
    if (groupBtn) {
      groupBtn.textContent = this.groupView ? this.t("time_scrubber.follow_single") : this.t("time_scrubber.follow_group")
      groupBtn.classList.toggle("is-active", this.groupView)
      groupBtn.hidden = Boolean(this.followMissed)
    }

    if (recenterBtn) {
      recenterBtn.hidden = this.followCameraLocked || this.followMissed
      recenterBtn.textContent = this.t("time_scrubber.follow_recenter")
    }

    if (handoffEl) {
      handoffEl.hidden = !showHandoff
      if (showHandoff && handoffMsg) {
        handoffMsg.textContent = this.t("time_scrubber.follow_handoff", { number: this.followHandoff.train_number })
      }
      if (handoffYes) handoffYes.textContent = this.t("time_scrubber.follow_handoff_yes")
      if (handoffNo) handoffNo.textContent = this.t("time_scrubber.follow_handoff_no")
    }

    if (metaEl) {
      if (this.pendingFollowTrainNumber && !vehicle) {
        metaEl.textContent = this.t("time_scrubber.follow_handoff_waiting", { number: this.pendingFollowTrainNumber })
      } else if (this.followMissed && !showHandoff) {
        metaEl.textContent = this.t("time_scrubber.follow_ended")
      } else if (!this.followCameraLocked && !showHandoff) {
        metaEl.textContent = this.t("time_scrubber.follow_unlocked")
      } else if (vehicle) {
        const fromName = this.vehicleStationLabel(vehicle, "from")
        const toName = this.vehicleStationLabel(vehicle, "to")
        const extras = []
        const journey = this.followJourneyKm(vehicle)
        if (Number.isFinite(journey)) extras.push(this.t("time_scrubber.journey_km", { km: journey.toFixed(1) }))
        const speed = this.followSpeedKmh(vehicle)
        if (Number.isFinite(speed) && speed > 1) extras.push(this.t("time_scrubber.speed_kmh", { speed: Math.round(speed) }))
        const segment = this.t("time_scrubber.segment", { from: fromName, to: toName })
        metaEl.textContent = extras.length ? `${segment} · ${extras.join(" · ")}` : segment
      } else {
        metaEl.textContent = this.t("time_scrubber.follow_tracking")
      }
    }
  }

  maybeArmFollowHandoff(vehicle) {
    const next = vehicle?.continues_as
    const number = String(next?.train_number || "").trim()
    if (!number || !this.followedVehicleKey) return

    const key = `${this.vehicleFollowKey(vehicle) || this.followedVehicleKey}->${next.trip_id || number}`
    if (this.followHandoffKey === key) return
    if (this.followHandoffDecision === "yes" || this.followHandoffDecision === "no") return

    this.followHandoffKey = key
    this.followHandoff = {
      train_number: number,
      trip_id: next.trip_id || null,
      route_id: next.route_id || null
    }
    this.followHandoffDecision = null
  }

  async acceptFollowHandoff() {
    const next = this.followHandoff
    if (!next?.train_number) return

    this.followHandoffDecision = "yes"
    this.pendingFollowTripId = next.trip_id ? `trip:${next.trip_id}` : null
    this.pendingFollowTrainNumber = String(next.train_number)
    this.followedTrainNumber = this.pendingFollowTrainNumber
    this.followedSoftId = this.pendingFollowTripId
    this.followedDestination = null
    this.followMissed = false
    this.followHandoff = null
    if (next.route_id) this.followedRouteId = next.route_id

    if (next.route_id && !this.layerVisible[next.route_id]) {
      const showIds = next.route_id === DANHAI_SCHEDULE_ROUTE_ID
        ? [ "danhai_lushan" ]
        : [ next.route_id ]
      await this.setRouteLayersVisible(showIds, true, { fitBounds: false })
    }

    if (!this.tryAdoptPendingFollowVehicle()) {
      this.vehicleRefreshImmediate = true
      this.scheduleVehicleRefresh()
      this.syncFollowBar()
    }
  }

  rejectFollowHandoff() {
    this.followHandoffDecision = "no"
    this.followHandoff = null
    this.stopFollowingVehicle()
  }

  tryAdoptPendingFollowVehicle() {
    if (
      !this.pendingFollowTripId &&
      !this.pendingFollowTrainNumber &&
      !this.pendingFollowDestination
    ) return false

    const marker = this.findVehicleMarkerForBoardFollow({
      tripId: this.pendingFollowTripId,
      trainNumber: this.pendingFollowTrainNumber,
      routeId: this.pendingFollowRouteId,
      minutes: this.pendingFollowMinutes,
      destinationName: this.pendingFollowDestination
    })
    if (!marker) return false

    this.startFollowingVehicle(marker._vehicleData, marker)
    return true
  }

  vehicleIconFor(vehicle, latlng = null) {
    const L = window.L
    if (this.vehicleCanvas) {
      return L.divIcon({
        className: "leaflet-div-icon vehicle-marker-icon vehicle-marker-icon--ghost",
        html: "",
        iconSize: [ 12, 12 ],
        iconAnchor: [ 6, 6 ]
      })
    }

    const zoom = this.map?.getZoom() ?? 12
    const color = this.normalizeHexColor(vehicle.color) || "#64748b"
    const status = vehicle.status || "on_time"
    const fg = this.contrastTextColor(color)
    const isHsr = this.isHsrVehicle(vehicle)
    const labelText = this.vehicleLabel(vehicle)

    if (zoom < VEHICLE_TAG_ZOOM) {
      const size = zoom <= 9 ? 10 : 14
      return L.divIcon({
        className: "leaflet-div-icon vehicle-marker-icon",
        html: `<div class="vehicle-dot vehicle-dot--${this.escapeHtml(status)}${isHsr ? " vehicle-dot--hsr" : ""}" style="--vehicle-color:${this.escapeHtml(color)};width:${size}px;height:${size}px"></div>`,
        iconSize: [ size, size ],
        iconAnchor: [ size / 2, size / 2 ]
      })
    }

    const bearing = this.vehicleBearingDegrees(vehicle, latlng)
    const approxW = Math.max(isHsr ? 34 : 28, String(labelText).length * (isHsr ? 7.5 : 9) + 14)
    const box = Math.max(approxW + 12, 28)
    const shortTurn = this.isShortTurnVehicle(vehicle)

    const tagClass = [
      "vehicle-tag",
      isHsr ? "vehicle-tag--hsr" : "",
      shortTurn ? "vehicle-tag--short-turn" : "",
      `vehicle-tag--${status}`
    ].filter(Boolean).join(" ")

    return L.divIcon({
      className: "leaflet-div-icon vehicle-marker-icon",
      html: `<div class="${tagClass}" style="--vehicle-color:${this.escapeHtml(color)};--vehicle-fg:${this.escapeHtml(fg)};--vehicle-bearing:${bearing}deg"><span class="vehicle-tag__label">${this.escapeHtml(labelText)}</span><span class="vehicle-tag__arrow" aria-hidden="true"></span></div>`,
      iconSize: [ box, box ],
      iconAnchor: [ box / 2, box / 2 ]
    })
  }

  vehicleLabel(vehicle) {
    if (this.isBusVehicle(vehicle)) {
      const plate = String(vehicle.train_number || vehicle.label || "").trim()
      if (plate) return plate
      const route = this.findRoute(vehicle.route_id)
      return this.routeDisplayName(route) || String(vehicle.route_id || "Bus")
    }

    if (this.isMetroVehicle(vehicle)) {
      const dest = String(vehicle.label || vehicle.destination_name || "").trim()
      if (dest) return dest
    }

    const num = String(vehicle.train_number || vehicle.label || "").trim()
    if (num) return num

    const route = this.findRoute(vehicle.route_id)
    const name = this.routeDisplayName(route)
    if (name) {
      const shortened = name.replace(/線$/, "").replace(/輕軌$/, "").replace(/捷運$/, "")
      if (/[\u4e00-\u9fff]/.test(shortened)) return shortened.slice(0, 2)
      return shortened.slice(0, 4)
    }

    return String(vehicle.route_id || (this.isEnglishLocale() ? "Train" : "列車")).slice(0, 4)
  }

  isShortTurnVehicle(vehicle) {
    return vehicle.service_kind === "short_turn" || String(vehicle.label || "").startsWith("往")
  }

  isMetroVehicle(vehicle) {
    const systemId = String(vehicle.system_id || "")
    return systemId.includes("metro") || systemId.endsWith("_lrt") || systemId === "lrt"
  }

  isBusVehicle(vehicle) {
    return String(vehicle?.system_id || "") === "bus" || Boolean(this.findRoute(vehicle?.route_id)?.city_id)
  }

  isHsrVehicle(vehicle) {
    return vehicle.system_id === "hsr" || vehicle.system_id === "taiwan_hsr" || vehicle.route_id === "taiwan_hsr"
  }

  normalizeHexColor(color) {
    if (!color) return null
    const value = String(color).trim()
    if (/^#[0-9a-fA-F]{6}$/.test(value)) return value
    if (/^#[0-9a-fA-F]{3}$/.test(value)) {
      return `#${value[1]}${value[1]}${value[2]}${value[2]}${value[3]}${value[3]}`
    }
    return value
  }

  contrastTextColor(hex) {
    const normalized = this.normalizeHexColor(hex)
    if (!normalized || !/^#[0-9a-fA-F]{6}$/.test(normalized)) return "#fff"

    const r = Number.parseInt(normalized.slice(1, 3), 16)
    const g = Number.parseInt(normalized.slice(3, 5), 16)
    const b = Number.parseInt(normalized.slice(5, 7), 16)
    return (0.299 * r + 0.587 * g + 0.114 * b) > 150 ? "#111111" : "#ffffff"
  }

  vehicleBearingDegrees(vehicle, latlng = null) {
    if (Number.isFinite(Number(vehicle?.azimuth))) return Number(vehicle.azimuth)

    const fromCoord = this.stationCoordForRef(vehicle.from_station_ref, vehicle.route_id) ||
      (Number.isFinite(vehicle.from_lat) ? [ vehicle.from_lat, vehicle.from_lng ] : null)
    const toCoord = this.stationCoordForRef(vehicle.to_station_ref, vehicle.route_id) ||
      (Number.isFinite(vehicle.to_lat) ? [ vehicle.to_lat, vehicle.to_lng ] : null)
    if (!fromCoord || !toCoord) return 0

    // Prefer track tangent near the vehicle when available.
    if (latlng) {
      const tracks = this.vehicleTracksFor(vehicle.route_id)
      const tangent = tracks?.length ? this.trackBearingNear(latlng, tracks) : null
      if (Number.isFinite(tangent)) return tangent
    }

    return this.vehiclePairBearingDegrees(fromCoord, toCoord)
  }

  isLiveGpsPositionSource(source) {
    const value = String(source || "")
    return value === "tdx_gps" || value === "bus_gps" || value === "ibus_gps" ||
      value === "flightradar24" || value === "marinetraffic" || value === "mot_ais"
  }

  // Keep aircraft near the standard airway; only large offsets stay off-track.
  flightPositionAlongCorridor(vehicle, rawLatLng) {
    const L = window.L
    if (!L || !rawLatLng) return null

    const tracks = this.vehicleTracksFor(vehicle.route_id)
    if (!tracks?.length) return rawLatLng

    const snapped = this.nearestPointOnLines(rawLatLng, tracks)
    if (!snapped) return rawLatLng

    const distance = rawLatLng.distanceTo(snapped)
    if (!(distance > 0)) return snapped
    if (distance <= FLIGHT_CORRIDOR_HARD_METERS) return snapped
    if (distance >= FLIGHT_CORRIDOR_SOFT_METERS) return rawLatLng

    const t = (distance - FLIGHT_CORRIDOR_HARD_METERS) /
      (FLIGHT_CORRIDOR_SOFT_METERS - FLIGHT_CORRIDOR_HARD_METERS)
    // Ease toward the raw GPS as the plane leaves the corridor.
    const eased = t * t
    return L.latLng(
      snapped.lat + (rawLatLng.lat - snapped.lat) * eased,
      snapped.lng + (rawLatLng.lng - snapped.lng) * eased
    )
  }

  trackBearingNear(latlng, tracks) {
    const L = window.L
    let best = null
    let bestDistance = Infinity

    for (const coords of tracks) {
      if (!coords || coords.length < 2) continue

      for (let i = 0; i < coords.length - 1; i += 1) {
        const a = L.latLng(coords[i][1], coords[i][0])
        const b = L.latLng(coords[i + 1][1], coords[i + 1][0])
        const mid = L.latLng((a.lat + b.lat) / 2, (a.lng + b.lng) / 2)
        const distance = latlng.distanceTo(mid)
        if (distance >= bestDistance) continue

        bestDistance = distance
        best = this.vehiclePairBearingDegrees([ a.lat, a.lng ], [ b.lat, b.lng ])
      }
    }

    return bestDistance < 400 ? best : null
  }

  vehiclePairBearingDegrees(fromCoord, toCoord) {
    const lat1 = (fromCoord[0] * Math.PI) / 180
    const lat2 = (toCoord[0] * Math.PI) / 180
    const dLng = ((toCoord[1] - fromCoord[1]) * Math.PI) / 180
    const y = Math.sin(dLng) * Math.cos(lat2)
    const x = Math.cos(lat1) * Math.sin(lat2) - Math.sin(lat1) * Math.cos(lat2) * Math.cos(dLng)
    return ((Math.atan2(y, x) * 180) / Math.PI + 360) % 360
  }

  interpolateVehiclePosition(vehicle) {
    const L = window.L
    if (!L) return null

    if (
      Number.isFinite(vehicle.lat) &&
      Number.isFinite(vehicle.lng) &&
      this.isLiveGpsPositionSource(vehicle.position_source)
    ) {
      const raw = L.latLng(vehicle.lat, vehicle.lng)
      if (vehicle.system_id === "flight" || vehicle.position_source === "flightradar24") {
        return this.flightPositionAlongCorridor(vehicle, raw) || raw
      }
      return raw
    }

    const progress = vehicle.progress ?? 0
    const chainPoint = this.chainagePointForVehicle(vehicle, progress)
    if (chainPoint) return L.latLng(chainPoint.lat, chainPoint.lng)

    const tracks = this.vehicleTracksFor(vehicle.route_id)

    let fromCoord = null
    let toCoord = null

    if (Number.isFinite(vehicle.from_lat) && Number.isFinite(vehicle.from_lng) &&
        Number.isFinite(vehicle.to_lat) && Number.isFinite(vehicle.to_lng)) {
      fromCoord = [ vehicle.from_lat, vehicle.from_lng ]
      toCoord = [ vehicle.to_lat, vehicle.to_lng ]
    } else {
      fromCoord = this.stationCoordForRef(vehicle.from_station_ref, vehicle.route_id)
      toCoord = this.stationCoordForRef(vehicle.to_station_ref, vehicle.route_id)
    }

    // Dwell / hop endpoints: snap to the station instead of scanning the full polyline.
    if (fromCoord && (progress <= 0 || vehicle.status === "stopped")) {
      return L.latLng(fromCoord[0], fromCoord[1])
    }
    if (toCoord && progress >= 1) {
      return L.latLng(toCoord[0], toCoord[1])
    }

    if (fromCoord && toCoord && tracks.length > 0) {
      const interpolated = this.interpolateAlongTracks(fromCoord, toCoord, progress, tracks)
      if (interpolated) return interpolated
    }

    if (fromCoord && toCoord) {
      const lat = fromCoord[0] + (toCoord[0] - fromCoord[0]) * progress
      const lng = fromCoord[1] + (toCoord[1] - fromCoord[1]) * progress
      return L.latLng(lat, lng)
    }

    if (Number.isFinite(vehicle.lat) && Number.isFinite(vehicle.lng)) {
      return L.latLng(vehicle.lat, vehicle.lng)
    }

    return null
  }

  stationCoordForRef(ref, routeId) {
    if (!ref || !routeId) return null

    const latlng = this.stationLatLng(routeId, ref)
    if (latlng) return [ latlng.lat, latlng.lng ]

    const byRoute = this.stationCoordsByRouteRef[routeId]
    if (!byRoute) return null

    if (byRoute[ref]) return [ byRoute[ref].lat, byRoute[ref].lng ]

    for (const part of this.transferStationRefs(ref)) {
      if (byRoute[part]) return [ byRoute[part].lat, byRoute[part].lng ]
    }

    const token = this.transferStationRefs(ref)[0]
    if (!token) return null

    const matchKey = Object.keys(byRoute).find((key) => {
      return key === token || this.transferStationRefs(key).includes(token)
    })
    if (!matchKey) return null

    return [ byRoute[matchKey].lat, byRoute[matchKey].lng ]
  }

  interpolateAlongTracks(fromCoord, toCoord, progress, tracks) {
    const L = window.L
    let best = null
    let bestScore = Infinity

    for (const coords of tracks) {
      if (!coords || coords.length < 2) continue

      const fromHit = this.chainHitForPoint(fromCoord[0], fromCoord[1], coords)
      const toHit = this.chainHitForPoint(toCoord[0], toCoord[1], coords)
      if (!fromHit || !toHit) continue

      // Reject tracks that don't actually pass near both stations (e.g. depot stubs).
      if (fromHit.distanceMeters > 250 || toHit.distanceMeters > 250) continue

      const spanMeters = Math.abs(toHit.distanceAlong - fromHit.distanceAlong)
      if (spanMeters < 40) continue

      // Prefer accurate snaps and a real inter-station span.
      const score = fromHit.distanceMeters + toHit.distanceMeters - (spanMeters * 0.001)
      if (score >= bestScore) continue

      bestScore = score
      best = { coords, fromHit, toHit }
    }

    if (!best) return null

    const targetAlong =
      best.fromHit.distanceAlong +
      ((best.toHit.distanceAlong - best.fromHit.distanceAlong) * Math.max(0, Math.min(1, progress)))

    const point = this.pointAlongPolyline(best.coords, targetAlong)
    if (!point) return null

    return L.latLng(point[1], point[0])
  }

  chainHitForPoint(lat, lon, coordinates) {
    let best = null
    let traveled = 0

    for (let segmentIndex = 0; segmentIndex < coordinates.length - 1; segmentIndex += 1) {
      const start = coordinates[segmentIndex]
      const finish = coordinates[segmentIndex + 1]
      const projection = this.projectLonLatOnSegment(lon, lat, start, finish)
      const segMeters = this.haversineMeters(start[1], start[0], finish[1], finish[0])
      const distanceAlong = traveled + (segMeters * projection.progress)
      const distanceMeters = this.haversineMeters(lat, lon, projection.projectedY, projection.projectedX)

      if (!best || distanceMeters < best.distanceMeters) {
        best = {
          index: segmentIndex + projection.progress,
          distanceAlong,
          distanceMeters
        }
      }

      traveled += segMeters
    }

    return best
  }

  pointAlongPolyline(coordinates, targetMeters) {
    if (!coordinates || coordinates.length < 2) return null

    let traveled = 0
    const total = this.polylineLengthMeters(coordinates)
    const target = Math.max(0, Math.min(total, targetMeters))

    for (let i = 0; i < coordinates.length - 1; i += 1) {
      const start = coordinates[i]
      const finish = coordinates[i + 1]
      const seg = this.haversineMeters(start[1], start[0], finish[1], finish[0])
      if (traveled + seg >= target || i === coordinates.length - 2) {
        const ratio = seg > 0 ? Math.max(0, Math.min(1, (target - traveled) / seg)) : 0
        return [
          start[0] + ((finish[0] - start[0]) * ratio),
          start[1] + ((finish[1] - start[1]) * ratio)
        ]
      }
      traveled += seg
    }

    return coordinates[coordinates.length - 1]
  }

  polylineLengthMeters(coordinates) {
    let total = 0
    for (let i = 0; i < coordinates.length - 1; i += 1) {
      const a = coordinates[i]
      const b = coordinates[i + 1]
      total += this.haversineMeters(a[1], a[0], b[1], b[0])
    }
    return total
  }

  haversineMeters(lat1, lon1, lat2, lon2) {
    const toRad = Math.PI / 180
    const dLat = (lat2 - lat1) * toRad
    const dLon = (lon2 - lon1) * toRad
    const a =
      Math.sin(dLat / 2) ** 2 +
      Math.cos(lat1 * toRad) * Math.cos(lat2 * toRad) * Math.sin(dLon / 2) ** 2
    return 2 * 6378137 * Math.asin(Math.min(1, Math.sqrt(a)))
  }

  vehiclePopupHtml(vehicle) {
    const color = vehicle.color || "#64748b"
    const source = vehicle.position_source || "unknown"
    const sourceLabel =
      source === "timetable" ? this.t("time_scrubber.source_timetable") :
      source === "station_timetable" ? this.t("time_scrubber.source_station_timetable") :
      source === "headway_estimate" ? this.t("time_scrubber.source_headway") :
      source === "timetable+live" ? this.t("time_scrubber.source_timetable_live") :
      source === "station_timetable+live" ? this.t("time_scrubber.source_station_timetable_live") :
      source === "headway_estimate+live" ? this.t("time_scrubber.source_headway_live") :
      source === "tdx_gps" ? this.t(this.isBusVehicle(vehicle) ? "time_scrubber.source_bus_gps" : "time_scrubber.source_gps") :
      source === "flightradar24" ? this.t("time_scrubber.source_flight_gps") :
      source === "marinetraffic" ? this.t("time_scrubber.source_ferry_gps") :
      source === "mot_ais" ? this.t("time_scrubber.source_ferry_ais") :
      this.t("time_scrubber.source_unknown")

    const delaySource = vehicle.delay_source || "none"
    const delayLabel =
      delaySource === "tdx_tra" ? this.t("time_scrubber.source_live_tra") :
      delaySource === "tdx_metro_liveboard" ? this.t("time_scrubber.source_live_metro") :
      null

    const liveApplied = String(source).includes("live") || this.isLiveGpsPositionSource(source) || String(delaySource).startsWith("tdx")
    const note = liveApplied
      ? this.t("time_scrubber.live_note")
      : this.t("time_scrubber.synthetic_note")

    const route = this.findRoute(vehicle.route_id)
    const routeName = this.routeDisplayName(route) || vehicle.route_id || "—"
    const title = this.isBusVehicle(vehicle)
      ? this.t("time_scrubber.bus_plate", { number: String(vehicle.train_number || vehicle.label || this.t("time_scrubber.no_train")) })
      : this.isMetroVehicle(vehicle)
        ? (vehicle.label || this.t("time_scrubber.destination", { name: String(vehicle.destination_name || this.t("time_scrubber.no_train")) }))
        : this.t("time_scrubber.train_number", { number: String(vehicle.train_number || vehicle.label || this.t("time_scrubber.no_train")) })

    const fromName = this.vehicleStationLabel(vehicle, "from")
    const toName = this.vehicleStationLabel(vehicle, "to")
    const direction = vehicle.direction ? String(vehicle.direction) : ""
    const shortTurnNote = this.isShortTurnVehicle(vehicle)
      ? `<div style="font-size:0.75rem;color:#b45309;margin-top:2px">${this.escapeHtml(this.t("time_scrubber.short_turn"))}</div>`
      : ""

    const delaySeconds = Number(vehicle.delay_seconds) || 0
    let delayLine = ""
    if (Math.abs(delaySeconds) >= 120) {
      const minutes = Math.round(Math.abs(delaySeconds) / 60)
      delayLine = delaySeconds > 0
        ? this.t("time_scrubber.delay_minutes", { minutes })
        : this.t("time_scrubber.early_minutes", { minutes })
    }

    const lines = [
      `<div style="font-weight:600;margin-bottom:4px">
        <span style="display:inline-block;width:8px;height:8px;border-radius:50%;background:${this.escapeHtml(color)};margin-right:4px;vertical-align:middle"></span>
        ${this.escapeHtml(title)}
      </div>`,
      shortTurnNote,
      `<div style="font-size:0.8rem;color:var(--muted-foreground)">${this.escapeHtml(this.t("time_scrubber.route", { name: routeName }))}</div>`
    ]

    if (direction) {
      lines.push(`<div style="font-size:0.8rem;color:var(--muted-foreground)">${this.escapeHtml(this.t("time_scrubber.direction", { name: direction }))}</div>`)
    }

    lines.push(
      `<div style="font-size:0.8rem;color:var(--muted-foreground);margin-top:2px">${this.escapeHtml(this.t("time_scrubber.segment", { from: fromName, to: toName }))}</div>`
    )

    if (delayLine) {
      lines.push(`<div style="font-size:0.8rem;color:#b45309;margin-top:4px">${this.escapeHtml(delayLine)}</div>`)
    }

    const continuesAs = String(vehicle.continues_as?.train_number || "").trim()
    if (continuesAs) {
      lines.push(`<div style="font-size:0.8rem;color:#b45309;margin-top:4px">${this.escapeHtml(this.t("time_scrubber.follow_handoff", { number: continuesAs }))}</div>`)
    }

    lines.push(
      `<div style="font-size:0.75rem;margin-top:6px;color:var(--muted-foreground)">${this.escapeHtml(sourceLabel)}</div>`
    )
    if (delayLabel) {
      lines.push(`<div style="font-size:0.7rem;color:var(--muted-foreground)">${this.escapeHtml(delayLabel)}</div>`)
    }
    lines.push(
      `<div style="font-size:0.7rem;color:#94a3b8;margin-top:6px">${this.escapeHtml(note)}</div>`
    )

    const following = this.isFollowingVehicle(vehicle)
    lines.push(
      `<button type="button" class="vehicle-follow-popup-btn" data-vehicle-${following ? "unfollow" : "follow"} style="margin-top:8px;width:100%;border:1px solid #cbd5e1;background:#f8fafc;border-radius:0.4rem;padding:0.35rem 0.5rem;font-size:0.75rem;cursor:pointer">
        ${this.escapeHtml(following ? this.t("time_scrubber.unfollow") : this.t("time_scrubber.follow_train"))}
      </button>`
    )

    return `<div style="min-width:180px">${lines.join("")}</div>`
  }

  notifyVehicleSummary(vehicles, liveMeta = {}) {
    const count = vehicles.length
    const live = Boolean(liveMeta.applied) || vehicles.some((vehicle) => {
      const source = String(vehicle.position_source || "")
      const delay = String(vehicle.delay_source || "")
      return source.includes("live") || this.isLiveGpsPositionSource(source) || delay.startsWith("tdx")
    })

    const scrubberEl = document.querySelector("[data-controller~='time-scrubber']")
    if (scrubberEl) {
      const scrubber = this.application.getControllerForElementAndIdentifier(scrubberEl, "time-scrubber")
      if (scrubber) scrubber.setVehicleSummary({ count, live })
    }
  }

  fitLayerBounds(layerId) {
    const group = this.layerGroups[layerId]
    if (!group || group.getLayers().length === 0 || !this.map) return

    try {
      const bounds = group.getBounds()
      if (bounds.isValid()) {
        this.map.fitBounds(bounds.pad(0.1))
      }
    } catch (error) {
      console.warn("Could not fit bounds for layer", layerId, error)
    }
  }

  simulationDateString() {
    if (!this.simulationAt) return null
    const date = new Date(this.simulationAt)
    if (Number.isNaN(date.getTime())) return null
    const shifted = new Date(date.getTime() + (8 * 60 * 60 * 1000))
    const year = shifted.getUTCFullYear()
    const month = String(shifted.getUTCMonth() + 1).padStart(2, "0")
    const day = String(shifted.getUTCDate()).padStart(2, "0")
    return `${year}-${month}-${day}`
  }

  isNearLiveClock() {
    if (!this.simulationAt) return false
    const sim = Date.parse(this.simulationAt)
    if (!Number.isFinite(sim)) return false
    return Math.abs(sim - Date.now()) <= LIVE_OVERLAY_WINDOW_MS
  }

  async ensureScheduleSnapshots(routeIds) {
    const date = this.simulationDateString()
    if (!date) return

    // Scrub events call this many times per second; only a date change may
    // cancel in-flight requests, otherwise concurrent callers share them.
    if (this.scheduleFetchDate !== date) {
      if (this.scheduleFetchController) this.scheduleFetchController.abort()
      this.scheduleFetchController = new AbortController()
      this.scheduleFetchDate = date
      this.scheduleInflight = new Map()
      this.scheduleRetryAfter = new Map()
    }

    const wanted = this.vehicleApiRouteIds(routeIds)
    const now = Date.now()
    const pending = new Set()
    const missing = []
    wanted.forEach((id) => {
      if (this.scheduleSnapshots[id] && this.scheduleSnapshots[id].date !== date) {
        delete this.scheduleSnapshots[id]
      }
      if (this.scheduleSnapshots[id]) return

      const inflight = this.scheduleInflight.get(id)
      if (inflight) {
        pending.add(inflight)
      } else if ((this.scheduleRetryAfter.get(id) || 0) <= now) {
        missing.push(id)
      }
    })

    if (missing.length > 0) {
      const request = this.fetchScheduleSnapshots(date, missing, this.scheduleFetchController.signal)
      missing.forEach((id) => this.scheduleInflight.set(id, request))
      pending.add(request)
    }
    if (pending.size === 0) return

    await Promise.all(pending)
  }

  async fetchScheduleSnapshots(date, routeIds, signal) {
    const settle = (ids, { failed = false } = {}) => {
      if (this.scheduleFetchDate !== date) return
      ids.forEach((id) => {
        this.scheduleInflight.delete(id)
        if (failed) this.scheduleRetryAfter.set(id, Date.now() + SCHEDULE_FETCH_RETRY_MS)
      })
    }

    for (let index = 0; index < routeIds.length; index += SCHEDULE_FETCH_CHUNK) {
      const chunk = routeIds.slice(index, index + SCHEDULE_FETCH_CHUNK)
      const params = new URLSearchParams({ date })
      chunk.forEach((id) => params.append("route_ids[]", id))

      try {
        const response = await fetch(`/api/schedules?${params}`, { signal })
        if (!response.ok) {
          settle(routeIds.slice(index), { failed: true })
          return
        }

        const data = await response.json()
        if (signal.aborted || this.scheduleFetchDate !== date) return

        const loaded = new Set()
        ;(data.routes || []).forEach((route) => {
          this.scheduleSnapshots[route.route_id] = { date: data.date, ...route }
          loaded.add(route.route_id)
        })
        chunk.forEach((id) => {
          if (!loaded.has(id)) this.scheduleSnapshots[id] = { date, route_id: id, trips: [] }
        })
        settle(chunk)
        this.scheduleDate = date
        this.refreshLocalFleet({ resync: true })
        if (this.booting) await this.yieldToPaint()
      } catch (error) {
        if (error?.name === "AbortError") return
        console.warn("schedules fetch failed", error)
        settle(routeIds.slice(index), { failed: true })
        return
      }
    }
  }

  scheduleSnapshotForLayer(routeId) {
    for (const scheduleId of this.vehicleApiRouteIds([ routeId ])) {
      const snap = this.scheduleSnapshots[scheduleId]
      if (snap?.trips?.length) return snap
    }

    return this.scheduleSnapshots[routeId] || null
  }

  buildLocalVehicles() {
    const atMin = this.minutesSinceMidnightFromIso(this.simulationAt)
    if (!Number.isFinite(atMin)) return []

    const vehicles = []
    const coveredScheduleIds = new Set()
    this.visibleRouteLayerIds().forEach((routeId) => {
      const snap = this.scheduleSnapshotForLayer(routeId)
      if (!snap?.trips?.length) return

      const scheduleKey = snap.route_id || routeId
      if (coveredScheduleIds.has(scheduleKey)) return
      coveredScheduleIds.add(scheduleKey)
      snap.trips.forEach((trip) => {
        const overlay = this.liveOverlayFor(trip, snap)
        const vehicle = {
          id: trip.id,
          soft_id: trip.id,
          train_number: trip.train_number,
          destination_name: trip.destination_name,
          label: this.isMetroSystemId(snap.system_id) ? trip.destination_name : trip.train_number,
          direction: trip.direction,
          trip_type: trip.trip_type,
          route_id: snap.route_id,
          system_id: snap.system_id,
          color: snap.color || DANHAI_LRT_COLOR,
          path: trip.path,
          continues_as: trip.continues_as,
          position_source: overlay?.position_source || trip.position_source || "timetable",
          delay_seconds: overlay?.delay_seconds || 0,
          delay_source: overlay?.delay_source || "none",
          lat: overlay?.lat,
          lng: overlay?.lng
        }
        if (!this.placeVehicleOnPath(vehicle, atMin)) return
        vehicles.push(vehicle)
      })
    })

    this.visibleRouteLayerIds().forEach((routeId) => {
      const scheduleIds = new Set(this.vehicleApiRouteIds([ routeId ]))
      if ([ ...scheduleIds ].some((id) => coveredScheduleIds.has(id))) return
      ;(this.serverVehicles || []).forEach((raw) => {
        if (!scheduleIds.has(raw.route_id) && raw.route_id !== routeId) return
        const vehicle = { ...raw }
        if (!this.placeVehicleOnPath(vehicle, atMin)) return
        vehicles.push(vehicle)
      })
    })

    return vehicles
  }

  isMetroSystemId(systemId) {
    return String(systemId || "").includes("metro") || String(systemId || "").endsWith("_lrt")
  }

  liveOverlayFor(trip, snap) {
    const byId = this.liveOverlayByKey[String(trip.id)]
    if (byId) return byId
    const train = String(trip.train_number || "").trim()
    if (!train) return null
    return this.liveOverlayByKey[`${snap.route_id}:${train}`] || this.liveOverlayByKey[train] || null
  }

  mergeLiveOverlay(vehicles, liveMeta = {}, { replace = true } = {}) {
    if (liveMeta.applied === false) {
      if (replace) this.liveOverlayByKey = {}
      return
    }

    const next = replace ? {} : { ...this.liveOverlayByKey }
    vehicles.forEach((vehicle) => {
      const overlay = {
        delay_seconds: Number(vehicle.delay_seconds) || 0,
        delay_source: vehicle.delay_source || "none",
        position_source: vehicle.position_source,
        lat: vehicle.lat,
        lng: vehicle.lng
      }
      if (vehicle.id) next[String(vehicle.id)] = overlay
      if (vehicle.train_number) {
        next[`${vehicle.route_id}:${vehicle.train_number}`] = overlay
        next[String(vehicle.train_number)] = overlay
      }
    })
    this.liveOverlayByKey = next
  }

  advanceExistingMarkers(vehicles) {
    const byId = {}
    vehicles.forEach((vehicle) => {
      byId[String(vehicle.id)] = vehicle
    })

    Object.entries(this.vehicleMarkersById).forEach(([id, marker]) => {
      const vehicle = byId[id]
      if (!vehicle) return
      marker._vehicleData = vehicle
      const latlng = this.interpolateVehiclePosition(vehicle)
      this.setVehicleMarkerVisible(marker, Boolean(latlng))
      if (latlng) this.moveVehicleMarker(marker, latlng)
    })
  }

  easedHopProgress(linear, vehicle) {
    const kind = motionKind(vehicle?.system_id, vehicle?.trip_type)
    return easedProgress(linear, kind)
  }

  ensureRouteChainage(routeId) {
    if (this.routeChainage[routeId]) return this.routeChainage[routeId]
    const line = longestTrackLine(this.vehicleTracksFor(routeId))
    const chainage = buildChainage(line)
    if (chainage) this.routeChainage[routeId] = chainage
    return chainage
  }

  stationKmOnRoute(routeId, ref) {
    const chainage = this.ensureRouteChainage(routeId)
    if (!chainage) return null
    const key = `${routeId}|${ref}`
    this.stationKmCache ||= new Map()
    if (this.stationKmCache.has(key)) return this.stationKmCache.get(key)

    const coord = this.stationCoordForRef(ref, routeId)
    const projection = coord ? nearestProjection(chainage, coord[1], coord[0]) : null
    const km = projection && projection.offsetKm <= HOP_CHAINAGE_MAX_OFFSET_KM ? projection.km : null
    this.stationKmCache.set(key, km)
    return km
  }

  // Branchy routes carry several track lines; pick the one both hop stations
  // sit on so trains never get projected onto the trunk from a branch.
  hopChainageFor(routeId, fromRef, toRef) {
    if (!routeId || !fromRef || !toRef) return null
    let entry = this.hopChainage[routeId]
    if (!entry) {
      const chainages = (this.vehicleTracksFor(routeId) || [])
        .filter((line) => Array.isArray(line) && line.length >= 2)
        .map((line) => buildChainage(line))
        .filter(Boolean)
      if (chainages.length === 0) return null
      entry = { chainages, projections: new Map(), hops: new Map() }
      this.hopChainage[routeId] = entry
    }

    const hopKey = `${fromRef}|${toRef}`
    if (entry.hops.has(hopKey)) return entry.hops.get(hopKey)

    const project = (ref) => {
      if (entry.projections.has(ref)) return entry.projections.get(ref)
      const coord = this.stationCoordForRef(ref, routeId)
      const list = coord
        ? entry.chainages.map((chainage) => nearestProjection(chainage, coord[1], coord[0]))
        : null
      entry.projections.set(ref, list)
      return list
    }

    const fromList = project(fromRef)
    const toList = project(toRef)
    let best = null
    if (fromList && toList) {
      entry.chainages.forEach((chainage, index) => {
        const from = fromList[index]
        const to = toList[index]
        if (!from || !to) return
        if (from.offsetKm > HOP_CHAINAGE_MAX_OFFSET_KM || to.offsetKm > HOP_CHAINAGE_MAX_OFFSET_KM) return
        const score = from.offsetKm + to.offsetKm
        if (!best || score < best.score) best = { chainage, fromKm: from.km, toKm: to.km, score }
      })
    }

    entry.hops.set(hopKey, best)
    return best
  }

  chainagePointForVehicle(vehicle, progress) {
    const hop = this.hopChainageFor(vehicle.route_id, vehicle.from_station_ref, vehicle.to_station_ref)
    if (!hop) return null
    const km = hop.fromKm + ((hop.toKm - hop.fromKm) * Math.max(0, Math.min(1, progress)))
    return pointAtDistance(hop.chainage, km)
  }

  followJourneyKm(vehicle) {
    const path = Array.isArray(vehicle?.path) ? vehicle.path : []
    const startKm = this.stationKmOnRoute(vehicle.route_id, path[0]?.r)
    const fromKm = this.stationKmOnRoute(vehicle.route_id, vehicle.from_station_ref)
    if (!Number.isFinite(startKm) || !Number.isFinite(fromKm)) return null

    const toKm = this.stationKmOnRoute(vehicle.route_id, vehicle.to_station_ref)
    const progress = Math.max(0, Math.min(1, Number(vehicle.progress) || 0))
    const nowKm = Number.isFinite(toKm) ? fromKm + ((toKm - fromKm) * progress) : fromKm
    return Math.abs(nowKm - startKm)
  }

  followSpeedKmh(vehicle) {
    if (vehicle?.status === "stopped") return 0
    const hopKm = Number.isFinite(vehicle.span_km)
      ? vehicle.span_km
      : (Number.isFinite(vehicle.from_km) && Number.isFinite(vehicle.to_km) ? Math.abs(vehicle.to_km - vehicle.from_km) : null)
    const hopMinutes = this.wrappedMinuteSpan(
      Number(vehicle.motion_departure_minutes),
      Number(vehicle.motion_arrival_minutes)
    )
    if (!(hopKm > 0) || !(hopMinutes > 0)) return null
    return speedKmh(vehicle.linear_progress ?? vehicle.progress ?? 0, {
      kind: motionKind(vehicle.system_id, vehicle.trip_type),
      hopKm,
      hopMinutes
    })
  }

  redrawVehicleCanvas(vehicles = null) {
    if (!this.vehicleCanvas) return
    const list = vehicles || this.buildLocalVehicles()
    const entries = list.map((vehicle) => {
      const latlng = this.interpolateVehiclePosition(vehicle)
      if (!latlng) return null
      return {
        id: vehicle.id,
        latlng,
        color: this.normalizeHexColor(vehicle.color) || "#64748b",
        label: this.vehicleLabel(vehicle),
        vehicle
      }
    }).filter(Boolean)
    this.vehicleCanvas.setVehicles(entries, {
      followedId: this.followedMarker?._vehicleData?.id || this.followedVehicleKey
    })
  }

  handleCanvasVehicleSelect(entry) {
    const marker = this.vehicleMarkersById[String(entry.id)]
    if (marker && this.map) {
      const popup = marker.getPopup()
      if (popup) {
        popup.setLatLng(marker.getLatLng()).openOn(this.map)
        this.bindVehiclePopupActions(marker)
        return
      }
    }
    if (entry.vehicle) this.startFollowingVehicle(entry.vehicle)
  }

  warmFollowTiles() {
    if (!this.map || !this.tileLayer || !this.map.hasLayer(this.tileLayer) || this.simulationSpeed < 10) return
    const latlng = this.followLastLatLng || this.followedMarker?.getLatLng()
    if (!latlng) return

    const now = performance.now()
    if (this._tileWarmAt && now - this._tileWarmAt < 450) return
    this._tileWarmAt = now

    const zoom = Math.round(this.map.getZoom() ?? 12)
    if (typeof this.tileLayer.getTileUrl !== "function") return

    const projected = this.map.project(latlng, zoom)
    const vehicle = this.followedMarker?._vehicleData
    const bearing = vehicle ? this.vehicleBearingDegrees(vehicle, latlng) : 0
    const rad = (bearing * Math.PI) / 180
    // Faster playback covers more ground before the next warm-up tick.
    const reach = Math.min(4, Math.max(1, this.simulationSpeed / 15))
    const centers = [ [ Math.floor(projected.x / 256), Math.floor(projected.y / 256) ] ]
    for (let step = 1; step <= Math.ceil(reach); step += 1) {
      const ahead = 280 * step
      centers.push([
        Math.floor((projected.x + Math.sin(rad) * ahead) / 256),
        Math.floor((projected.y - Math.cos(rad) * ahead) / 256)
      ])
    }

    this._warmedTiles ||= new Set()
    if (this._warmedTiles.size > 2000) this._warmedTiles.clear()
    centers.forEach(([ cx, cy ]) => {
      for (let dx = -1; dx <= 1; dx += 1) {
        for (let dy = -1; dy <= 1; dy += 1) {
          const url = this.tileLayer.getTileUrl({ x: cx + dx, y: cy + dy, z: zoom })
          if (!url || this._warmedTiles.has(url)) continue
          this._warmedTiles.add(url)
          const img = new Image()
          img.referrerPolicy = "no-referrer"
          img.src = url
        }
      }
    })
  }

  stationBoardRows(ref, routeId = null, windowMinutes = STATION_BOARD_MINUTES) {
    this.ensureStationBoardClock()
    const period = this.boardPeriodSpec()
    const atMin = period.from == null ? this.stationBoardMinutes : period.from
    if (!Number.isFinite(atMin) || !ref) return []

    const tokens = this.transferStationRefs(ref)
    const rows = []
    const routeIds = routeId
      ? this.stationBoardRouteIds(routeId)
      : this.visibleRouteLayerIds().flatMap((id) => this.stationBoardRouteIds(id))

    Array.from(new Set(routeIds)).forEach((id) => {
      const snap = this.scheduleSnapshots[id]
      snap?.trips?.forEach((trip) => {
        (trip.path || []).forEach((stop) => {
          if (stop.t) return
          const stopTokens = this.transferStationRefs(stop.r)
          if (!tokens.some((token) => stopTokens.includes(token) || token === stop.r || stop.r === ref)) return
          const arrival = Number(stop.a)
          const departure = Number(stop.d)
          const sortMin = Number.isFinite(departure) ? departure : arrival
          if (!Number.isFinite(sortMin)) return
          const clockMin = ((sortMin % 1440) + 1440) % 1440
          let wait = sortMin - atMin
          if (wait < -120) wait += 1440
          if (period.from != null) {
            if (clockMin < period.from || clockMin >= period.until) return
          } else if (wait < -0.5 || wait > windowMinutes) {
            return
          }
          rows.push({
            id: trip.id,
            train_number: trip.train_number,
            destination_name: trip.destination_name,
            route_id: id,
            wait,
            arrival: Number.isFinite(arrival) ? this.formatClockMinutes(arrival) : null,
            departure: Number.isFinite(departure) ? this.formatClockMinutes(departure) : null,
            arrival_minutes: Number.isFinite(arrival) ? arrival : null,
            departure_minutes: Number.isFinite(departure) ? departure : null,
            source: "timetable"
          })
        })
      })
    })

    const sorter = period.from != null
      ? (a, b) => (a.departure_minutes ?? a.arrival_minutes ?? 0) - (b.departure_minutes ?? b.arrival_minutes ?? 0)
      : (a, b) => a.wait - b.wait
    return rows.sort(sorter).slice(0, period.from != null ? 80 : 40)
  }

  stationBoardRouteIds(routeId) {
    const id = String(routeId || "")
    if (!id) return []
    return STATION_BOARD_ROUTE_ALIASES[id] || [ id ]
  }

  vehicleApiRouteIds(routeIds) {
    return [ ...new Set(
      Array.from(routeIds || []).flatMap((routeId) => VEHICLE_ROUTE_ALIASES[routeId] || [ routeId ])
    ) ]
  }

  formatClockMinutes(minutes) {
    if (!Number.isFinite(minutes)) return null
    const wrapped = ((minutes % 1440) + 1440) % 1440
    const hour = Math.floor(wrapped / 60)
    const minute = Math.floor(wrapped % 60)
    return `${String(hour).padStart(2, "0")}:${String(minute).padStart(2, "0")}`
  }

  ensureStationBoardClock() {
    if (!this.stationBoardDate) {
      this.stationBoardDate = this.taipeiDateString(this.simulationAt)
    }
    if (!Number.isFinite(this.stationBoardMinutes)) {
      const minutes = this.minutesSinceMidnightFromIso(this.simulationAt)
      this.stationBoardMinutes = Number.isFinite(minutes) ? minutes : this.minutesSinceMidnightFromIso(new Date().toISOString())
    }
    if (!this.stationBoardPeriod) this.stationBoardPeriod = "upcoming"
  }

  boardPeriodSpec() {
    return BOARD_PERIODS.find((item) => item.id === this.stationBoardPeriod) || BOARD_PERIODS[0]
  }

  taipeiDateString(iso) {
    const date = new Date(iso || this.simulationAt || Date.now())
    if (Number.isNaN(date.getTime())) return this.taipeiDateString(Date.now())
    const shifted = new Date(date.getTime() + TAIPEI_OFFSET_MS)
    const year = shifted.getUTCFullYear()
    const month = String(shifted.getUTCMonth() + 1).padStart(2, "0")
    const day = String(shifted.getUTCDate()).padStart(2, "0")
    return `${year}-${month}-${day}`
  }

  taipeiIsoFromDateAndMinutes(dateStr, minutes) {
    const [ year, month, day ] = String(dateStr || "").split("-").map((part) => Number.parseInt(part, 10))
    if (![ year, month, day ].every(Number.isFinite)) return this.simulationAt
    const safeMinutes = Number.isFinite(minutes) ? minutes : 8 * 60
    const hours = Math.floor(safeMinutes / 60) % 24
    const mins = Math.floor(safeMinutes % 60)
    return new Date(Date.UTC(year, month - 1, day, hours, mins, 0) - TAIPEI_OFFSET_MS).toISOString()
  }

  stationBoardAtIso() {
    this.ensureStationBoardClock()
    const period = this.boardPeriodSpec()
    let minutes = period.from == null ? this.stationBoardMinutes : period.jump
    if (period.from != null && minutes < 3 * 60) minutes = 8 * 60
    return this.taipeiIsoFromDateAndMinutes(this.stationBoardDate, minutes)
  }

  formatBoardTimeInput(minutes) {
    const wrapped = Number.isFinite(minutes) ? ((minutes % 1440) + 1440) % 1440 : 0
    const hour = String(Math.floor(wrapped / 60)).padStart(2, "0")
    const minute = String(Math.floor(wrapped % 60)).padStart(2, "0")
    return `${hour}:${minute}`
  }

  parseBoardTimeInput(value) {
    const match = String(value || "").match(/^(\d{1,2}):(\d{2})/)
    if (!match) return null
    const hours = Number.parseInt(match[1], 10)
    const minutes = Number.parseInt(match[2], 10)
    if (!Number.isFinite(hours) || !Number.isFinite(minutes)) return null
    return hours * 60 + minutes
  }

  renderStationBoardControls() {
    this.ensureStationBoardClock()
    const date = this.escapeHtml(this.stationBoardDate)
    const time = this.escapeHtml(this.formatBoardTimeInput(this.stationBoardMinutes))
    const chips = BOARD_PERIODS.map((period) => {
      const active = period.id === this.stationBoardPeriod ? " is-active" : ""
      return `<button type="button" class="station-board__chip${active}" data-board-period="${period.id}">${this.escapeHtml(this.t(`explore.board_period_${period.id}`))}</button>`
    }).join("")

    return `<div class="station-board__controls">
      <input type="date" class="station-board__date" data-board-date value="${date}" aria-label="${this.escapeHtml(this.t("explore.board_date"))}">
      <input type="time" class="station-board__time" data-board-time value="${time}" step="60" aria-label="${this.escapeHtml(this.t("explore.board_time"))}">
      <div class="station-board__periods">${chips}</div>
    </div>`
  }

  stationBoardShell(ref, routeId, stationName) {
    const rows = this.stationBoardRows(ref, routeId)
    const name = stationName || ref || ""
    return `<div data-station-board data-ref="${this.escapeHtml(ref || "")}" data-route="${this.escapeHtml(routeId || "")}" data-name="${this.escapeHtml(name)}">${this.renderStationBoard(rows, name, { loading: rows.length === 0 })}</div>`
  }

  busStationBoardShell(ref, routeId, stationName) {
    const name = stationName || ref || ""
    return `<div data-station-board data-bus-board="1" data-ref="${this.escapeHtml(ref || "")}" data-route="${this.escapeHtml(routeId || "")}" data-name="${this.escapeHtml(name)}">${this.renderBusArrivals([], name, { loading: true })}</div>`
  }

  renderBusArrivals(arrivals, stationName, { loading, error, platform = null } = {}) {
    const titleName = platform ? `${stationName || ""} ${platform}`.trim() : (stationName || "")
    const title = this.escapeHtml(this.t("explore.board_title", { name: titleName }))
    let body = ""
    if (loading) {
      body = `<div class="station-board__empty">${this.escapeHtml(this.t("explore.board_loading"))}</div>`
    } else if (error) {
      body = `<div class="station-board__empty">${this.escapeHtml(this.t("bus.arrivals_error"))}</div>`
    } else if (!arrivals || arrivals.length === 0) {
      body = `<div class="station-board__empty">${this.escapeHtml(this.t("bus.arrivals_empty"))}</div>`
    } else {
      const sorted = [ ...arrivals ].sort((a, b) => {
        const aSec = Number.isFinite(a?.estimate_seconds) ? a.estimate_seconds : Number.POSITIVE_INFINITY
        const bSec = Number.isFinite(b?.estimate_seconds) ? b.estimate_seconds : Number.POSITIVE_INFINITY
        if (aSec !== bSec) return aSec - bSec
        return String(a?.route_name || "").localeCompare(String(b?.route_name || ""), "zh-Hant")
      })
      const items = sorted.map((row) => {
        const eta = this.formatBusArrivalEta(row)
        const route = row.route_name || ""
        const dest = row.destination_name || ""
        const plate = row.plate || ""
        return `<div class="station-board__row station-board__row--static station-board__row--bus">
          <span class="station-board__time">${this.escapeHtml(eta)}</span>
          <span class="station-board__route">${this.escapeHtml(route)}</span>
          <span class="station-board__toward">${dest ? this.escapeHtml(`${this.t("bus.arrivals_toward")}${this.isEnglishLocale() ? " " : ""}${dest}`) : ""}</span>
          <span class="station-board__plate">${this.escapeHtml(plate)}</span>
        </div>`
      }).join("")
      body = `<div class="station-board__cols station-board__cols--bus-head">
        <span>${this.escapeHtml(this.t("bus.arrivals_eta"))}</span>
        <span>${this.escapeHtml(this.t("bus.arrivals_route"))}</span>
        <span>${this.escapeHtml(this.t("bus.arrivals_toward"))}</span>
        <span>${this.escapeHtml(this.t("bus.arrivals_plate"))}</span>
      </div>
      ${items}`
    }

    return `<div class="station-board" data-bus-arrivals>
      <div class="station-board__title">${title}</div>
      ${body}
    </div>`
  }

  formatBusArrivalEta(row) {
    // Prefer TDX StopStatus codes when present (0 normal … 4 no service today).
    const code = row.stop_status == null ? null : Number(row.stop_status)
    if (code === 4) return this.t("bus.arrivals_off_today")
    if (code === 3) return this.t("bus.arrivals_no_service")
    if (code === 2) return this.t("bus.arrivals_skipped")
    if (code === 1 || row.status === "not_departed") {
      if (row.next_bus_time) return this.t("bus.arrivals_next_bus", { time: row.next_bus_time })
      return this.t("bus.arrivals_not_departed")
    }
    if (row.status === "no_service") return this.t("bus.arrivals_off_today")
    if (row.status === "skipped") return this.t("bus.arrivals_skipped")
    if (row.status === "last_passed") return this.t("bus.arrivals_no_service")
    if (row.estimate_seconds == null) {
      if (row.next_bus_time) return this.t("bus.arrivals_next_bus", { time: row.next_bus_time })
      return this.t("bus.arrivals_no_data")
    }
    if (row.estimate_seconds <= 30 || (row.status === "arriving" && row.estimate_seconds <= 60)) {
      return this.t("bus.arrivals_approaching")
    }
    const minutes = Math.max(1, Math.round(row.estimate_seconds / 60))
    return this.t("bus.arrivals_minutes", { count: minutes })
  }

  renderBusStationBoardPlaceholder(stationName) {
    return this.renderBusArrivals([], stationName, { loading: true })
  }

  busStopInfoHtml(feature, routeId, stationName) {
    const route = this.findRoute(routeId)
    const name = this.escapeHtml(stationName || feature?.properties?.name || "")
    const direction = feature?.properties?.direction
    const directionLabel = direction === 0 || direction === "0"
      ? this.t("sections.outbound")
      : direction === 1 || direction === "1"
        ? this.t("sections.inbound")
        : null
    const routeName = route ? this.escapeHtml(this.routeDisplayName(route) || feature?.properties?.line || routeId || "") : ""

    const meta = []
    const platform = (this.isEnglishLocale() && feature?.properties?.platform_en) || feature?.properties?.platform
    if (platform) meta.push(`<span class="bus-platform-badge">${this.escapeHtml(platform)}</span>`)
    if (feature?.properties?.note) {
      meta.push(`<span class="bus-platform-badge">${this.escapeHtml(feature.properties.note)}</span>`)
    }
    if (feature?.properties?.timed_skip) {
      const detail = this.escapeHtml(this.timedSkipDetailText(feature.properties.timed_skip))
      meta.push(`<span class="bus-platform-badge bus-platform-badge--timed-skip" title="${detail}">${this.escapeHtml(this.t("bus.timed_skip_stop"))}</span>`)
    }
    if (directionLabel) meta.push(`<span>${this.escapeHtml(directionLabel)}</span>`)
    if (route && routeName) {
      meta.push(`<button type="button" class="bus-stop-info__route-link" data-route-preview="${this.escapeHtml(routeId)}">${routeName}</button>`)
    }

    return `<div class="bus-stop-info">
      <div class="bus-stop-info__name">${name}</div>
      ${meta.length ? `<div class="bus-stop-info__meta">${meta.join('<span class="bus-stop-info__sep">·</span>')}</div>` : ""}
    </div>`
  }

  busThroughRoutesShell(feature, routeId) {
    const stationId = feature?.properties?.station_id || ""
    const name = feature?.properties?.name || ""
    const coords = feature?.geometry?.coordinates || []
    const lon = coords[0]
    const lat = coords[1]
    return `<div data-bus-through-routes data-route="${this.escapeHtml(routeId || "")}" data-station-id="${this.escapeHtml(stationId)}" data-name="${this.escapeHtml(name)}" data-lon="${this.escapeHtml(lon ?? "")}" data-lat="${this.escapeHtml(lat ?? "")}">
      <div class="bus-through-routes">
        <div class="bus-through-routes__title">${this.escapeHtml(this.t("bus.through_routes"))}</div>
        <div class="bus-through-routes__empty">${this.escapeHtml(this.t("bus.through_routes_loading"))}</div>
      </div>
    </div>`
  }

  busArrivalsShell(feature, routeId, stationName) {
    const ref = feature?.properties?.ref || ""
    const name = stationName || feature?.properties?.name || ref
    return `<div data-bus-arrivals-host data-ref="${this.escapeHtml(ref)}" data-route="${this.escapeHtml(routeId || "")}" data-name="${this.escapeHtml(name)}">
      ${this.renderBusArrivals([], name, { loading: true })}
    </div>`
  }

  async hydrateBusStopPopup(root, feature, routeId, name) {
    const throughHost = root?.querySelector?.("[data-bus-through-routes]") || null
    const arrivalsHost = root?.querySelector?.("[data-bus-arrivals-host]") || null
    if (!throughHost && !arrivalsHost) return

    const sink = {}
    const routes = await this.lookupBusThroughRoutes(feature, routeId, sink)
    const groups = sink.groups || []
    const { displayGroups } = groups.length >= 2
      ? this.consolidateBusStopGroups(groups)
      : { displayGroups: groups }
    const current = displayGroups.find((group) => group.current) || displayGroups[0] || null
    this.renderBusStopGroups(root, groups, { feature, routeId, name })
    const boardRoutes = current?.routes?.length ? current.routes : routes
    if (throughHost) throughHost.innerHTML = this.renderBusThroughRoutes(boardRoutes, routeId)
    if (arrivalsHost) await this.hydrateBusArrivals(arrivalsHost, feature, routeId, name, boardRoutes, current)
  }

  // Several same-name stop groups nearby (opposite kerbs, bays around a
  // terminal): let the rider pick which one the board is about. Multi-bay
  // hubs (板橋公車站、淡水轉運站…) get a dedicated platform switcher.
  renderBusStopGroups(root, groups, { feature, routeId, name }) {
    const host = root?.querySelector?.("[data-bus-stop-groups]")
    if (!host) return
    this.clearBusStopGroupMarkers()
    if (!groups || groups.length < 2) {
      host.hidden = true
      host.innerHTML = ""
      return
    }

    const { platforms, others, displayGroups } = this.consolidateBusStopGroups(groups)
    const platformMode = platforms.length >= 2
    const places = displayGroups.map((group) => this.busStopGroupPlace(group))
    const labels = displayGroups.map((group, index) => `${this.busStopGroupName(group)}|${places[index]}`)
    const wheres = displayGroups.map((group, index) => {
      if (platformMode && this.busStopGroupPlatform(group)) {
        return this.busStopGroupPlace(group) || this.t("bus.stop_group_routes", { count: (group.routes || []).length })
      }
      const place = places[index]
      const unique = place && labels.indexOf(labels[index]) === labels.lastIndexOf(labels[index])
      return (unique && place) || (group.current
        ? this.t("bus.stop_group_here")
        : this.t("bus.stop_group_offset", { direction: this.compassLabel(group.bearing), meters: group.distance_m }))
    })

    let html = ""
    if (platformMode) {
      const platformChips = platforms.map((group) => {
        const platform = this.busStopGroupPlatform(group)
        const count = this.t("bus.stop_group_routes", { count: (group.routes || []).length })
        return `<button type="button" class="bus-stop-groups__chip bus-stop-groups__chip--platform${group.current ? " is-active" : ""}" data-stop-group="${this.escapeHtml(group.id)}" aria-pressed="${group.current ? "true" : "false"}">
          <span class="bus-platform-badge">${this.escapeHtml(platform)}</span>
          <span class="bus-stop-groups__count">${this.escapeHtml(count)}</span>
        </button>`
      }).join("")
      html += `<div class="bus-stop-groups__title">${this.escapeHtml(this.t("bus.platforms_title"))}</div>
        <div class="bus-stop-groups__list bus-stop-groups__list--platforms">${platformChips}</div>`
      if (others.length) {
        const otherChips = others.map((group, index) => {
          const where = wheres[platforms.length + index]
          const stopName = group.name && group.name !== name
            ? `<span class="bus-stop-groups__name">${this.escapeHtml(this.busStopGroupName(group))}</span>`
            : ""
          const count = this.t("bus.stop_group_routes", { count: (group.routes || []).length })
          return `<button type="button" class="bus-stop-groups__chip${group.current ? " is-active" : ""}" data-stop-group="${this.escapeHtml(group.id)}" aria-pressed="${group.current ? "true" : "false"}">
            ${stopName}<span class="bus-stop-groups__where">${this.escapeHtml(where)}</span>
            <span class="bus-stop-groups__count">${this.escapeHtml(count)}</span>
          </button>`
        }).join("")
        html += `<div class="bus-stop-groups__title" style="margin-top:0.35rem">${this.escapeHtml(this.t("bus.platforms_other"))}</div>
          <div class="bus-stop-groups__list">${otherChips}</div>`
      }
    } else {
      const chips = displayGroups.map((group, index) => {
        const where = wheres[index]
        const stopName = group.name && group.name !== name
          ? `<span class="bus-stop-groups__name">${this.escapeHtml(this.busStopGroupName(group))}</span>`
          : ""
        const count = this.t("bus.stop_group_routes", { count: (group.routes || []).length })
        const platform = this.busStopGroupPlatform(group)
        return `<button type="button" class="bus-stop-groups__chip${group.current ? " is-active" : ""}" data-stop-group="${this.escapeHtml(group.id)}" aria-pressed="${group.current ? "true" : "false"}">
          ${platform ? `<span class="bus-platform-badge">${this.escapeHtml(platform)}</span>` : ""}${stopName}<span class="bus-stop-groups__where">${this.escapeHtml(where)}</span>
          <span class="bus-stop-groups__count">${this.escapeHtml(count)}</span>
        </button>`
      }).join("")
      html = `<div class="bus-stop-groups__title">${this.escapeHtml(this.t("bus.stop_groups_title", { count: displayGroups.length }))}</div>
        <div class="bus-stop-groups__list">${chips}</div>`
    }

    host.hidden = false
    host.innerHTML = html

    const activate = (group) => {
      host.querySelectorAll("[data-stop-group]").forEach((chip) => {
        const active = chip.dataset.stopGroup === group.id
        chip.classList.toggle("is-active", active)
        chip.setAttribute("aria-pressed", active ? "true" : "false")
        if (active) chip.scrollIntoView?.({ inline: "nearest", block: "nearest" })
      })
      this.styleBusStopGroupMarkers(group.id)
      void this.selectBusStopGroup(root, group, { feature, routeId, name })
    }

    host.querySelectorAll("[data-stop-group]").forEach((chip) => {
      chip.addEventListener("click", () => {
        const group = displayGroups.find((entry) => entry.id === chip.dataset.stopGroup)
        if (group) activate(group)
      })
    })
    this.showBusStopGroupMarkers(displayGroups, wheres, activate)

    const current = displayGroups.find((group) => group.current) || displayGroups[0]
    if (current) this.syncBusStopPanelHead(root, name, this.busStopGroupPlatform(current))
  }

  // Merge poles that share a platform bay (e.g. OSM “第四月台” road twin).
  consolidateBusStopGroups(groups) {
    const platforms = []
    const others = []
    const byPlatform = new Map()

    groups.forEach((group) => {
      const platform = this.busStopGroupPlatform(group)
      if (!platform) {
        others.push(group)
        return
      }
      const existing = byPlatform.get(platform)
      if (!existing) {
        const copy = {
          ...group,
          platform,
          routes: [ ...(group.routes || []) ],
          stop_uids: [ ...(group.stop_uids || []) ],
          memberIds: [ group.id ]
        }
        byPlatform.set(platform, copy)
        platforms.push(copy)
        return
      }
      existing.memberIds.push(group.id)
      existing.stop_uids = [ ...new Set([ ...(existing.stop_uids || []), ...(group.stop_uids || []) ]) ]
      const seen = new Set((existing.routes || []).map((route) => route.id))
      ;(group.routes || []).forEach((route) => {
        if (!route?.id || seen.has(route.id)) return
        seen.add(route.id)
        existing.routes.push(route)
      })
      if (group.current) {
        existing.current = true
        existing.id = group.id
        existing.lat = group.lat
        existing.lon = group.lon
        existing.distance_m = group.distance_m
      }
      if ((group.routes || []).length > (existing.routes || []).length && !existing.current) {
        existing.lat = group.lat
        existing.lon = group.lon
      }
    })

    platforms.sort((a, b) => this.platformSortKey(this.busStopGroupPlatform(a)) - this.platformSortKey(this.busStopGroupPlatform(b))
      || String(this.busStopGroupPlatform(a)).localeCompare(String(this.busStopGroupPlatform(b)), "zh-Hant"))

    if (!platforms.some((group) => group.current) && platforms.length && !others.some((group) => group.current)) {
      platforms[0].current = true
    }

    return { platforms, others, displayGroups: [ ...platforms, ...others ] }
  }

  platformFromText(text) {
    const match = String(text || "").match(/(?:第|交)?[0-9０-９一二三四五六七八九十A-Z]+(?:號[0-9０-９]+)*號?月台/)
    return match?.[0] || null
  }

  platformSortKey(label) {
    const text = String(label || "")
    const numerals = { 一: 1, 二: 2, 三: 3, 四: 4, 五: 5, 六: 6, 七: 7, 八: 8, 九: 9, 十: 10 }
    const match = text.match(/第([0-9０-９]+|[一二三四五六七八九十]+|[A-Z])/)
    if (!match) return 999
    const token = match[1]
    if (/^[A-Z]$/.test(token)) return 100 + token.charCodeAt(0)
    if (numerals[token] != null) return numerals[token]
    const digits = token.replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 0xFEE0))
    const num = Number(digits)
    return Number.isFinite(num) ? num : 999
  }

  syncBusStopPanelHead(root, name, platform = null) {
    const strong = root?.querySelector?.(".map-float-panel__head strong")
    if (!strong) return
    const label = name || ""
    strong.replaceChildren()
    strong.append(document.createTextNode(label))
    if (platform) strong.append(this.buildPlatformBadge(platform))
  }

  // Every candidate pole from the picker, so the rider can see where each one is.
  showBusStopGroupMarkers(groups, wheres, onSelect) {
    if (!this.map || !window.L) return
    const L = window.L
    if (!this.map.getPane("busStopGroups")) {
      this.map.createPane("busStopGroups").style.zIndex = 660
    }
    this.busStopGroupLayer = L.layerGroup().addTo(this.map)
    this.busStopGroupMarkers = new Map()
    groups.forEach((group, index) => {
      if (!Number.isFinite(group.lat) || !Number.isFinite(group.lon)) return
      const marker = L.circleMarker([ group.lat, group.lon ], {
        radius: 7,
        color: "#ffffff",
        weight: 2,
        fillOpacity: 1,
        pane: "busStopGroups"
      })
      marker.bindTooltip(this.escapeHtml(`${this.busStopGroupName(group)} ${this.busStopGroupPlatform(group) || ""} ${wheres[index] || ""}`.replace(/\s+/g, " ").trim()), { direction: "top", offset: [ 0, -6 ] })
      marker.on("click", (event) => {
        if (event.originalEvent) window.L.DomEvent.stop(event.originalEvent)
        onSelect(group)
      })
      marker.addTo(this.busStopGroupLayer)
      this.busStopGroupMarkers.set(group.id, marker)
    })
    this.styleBusStopGroupMarkers(groups.find((group) => group.current)?.id)

    const latlngs = [ ...this.busStopGroupMarkers.values() ].map((marker) => marker.getLatLng())
    if (latlngs.length === 0) return
    const bounds = L.latLngBounds(latlngs)
    if (!this.map.getBounds().contains(bounds)) {
      this.map.fitBounds(bounds.pad(0.25), { maxZoom: this.map.getZoom(), animate: true })
    }
  }

  styleBusStopGroupMarkers(activeId) {
    this.busStopGroupMarkers?.forEach((marker, id) => {
      const active = id === activeId
      marker.setStyle({ fillColor: active ? "#2563eb" : "#64748b", radius: active ? 8 : 6 })
      if (active) marker.bringToFront()
    })
  }

  clearBusStopGroupMarkers() {
    this.busStopGroupLayer?.remove()
    this.busStopGroupLayer = null
    this.busStopGroupMarkers = null
  }

  // Gray route-number badge. Hidden when a bus route's number is already its name.
  routeRefBadge(route) {
    const ref = String(route?.ref || "")
    if (!ref) return ""
    if (route?.city_id && ref === (this.routeDisplayName(route) || "")) return ""
    return ref
  }

  // Route number for chips; Chinese refs (紅1, 小黃公車701) use the English name minus its via part.
  routeShortLabel(route) {
    const ref = route?.ref || ""
    if (!this.isEnglishLocale() || !/[\u4e00-\u9fff]/.test(ref) || !route?.name_en) return ref
    return route.name_en.replace(/\s*\([^()]*\)\s*$/, "") || ref
  }

  busStopGroupName(group) {
    const name = (this.isEnglishLocale() && group?.name_en) || group?.name || ""
    return this.displayRareHan(name)
  }

  busStopGroupPlatform(group) {
    if (this.isEnglishLocale() && group?.platform_en) return group.platform_en
    return group?.platform || this.platformFromText(group?.name) || this.platformFromText(group?.road) || null
  }

  busStopGroupPlace(group) {
    const english = this.isEnglishLocale()
    // OSM names the bay itself (板橋公車站第四月台); the platform badge already says it.
    const roadRaw = group.platform && /月台/.test(group.road || "") ? null : ((english && group.road_en) || group.road)
    const towardRaw = (english && group.toward_en) || group.toward
    const road = this.displayRareHan(roadRaw)
    const toward = this.displayRareHan(towardRaw)
    if (road && toward) return this.t("bus.stop_group_road_toward", { road, toward })
    if (toward) return this.t("bus.stop_group_toward", { toward })
    return road || null
  }

  // CJK Ext. C 𫙮 (U+2B66E) and similar chars most UI fonts cannot draw.
  // Match Geojson::RareHan — 瑞芳𫙮魚坑 → 傑魚坑 on local signs.
  displayRareHan(text) {
    if (!text) return text
    return String(text).replaceAll("\u{2B66E}", "傑")
  }

  async selectBusStopGroup(root, group, { feature, routeId, name }) {
    const latlng = [ group.lat, group.lon ]
    const platform = this.busStopGroupPlatform(group)
    this.syncBusStopPanelHead(root, name || this.busStopGroupName(group), platform)
    this.highlightBusStopGroup(latlng)
    if (this.map && !this.map.getBounds().pad(-0.15).contains(latlng)) this.map.panTo(latlng, { animate: true })

    const throughHost = root.querySelector("[data-bus-through-routes]")
    if (throughHost) throughHost.innerHTML = this.renderBusThroughRoutes(group.routes || [], routeId)
    const arrivalsHost = root.querySelector("[data-bus-arrivals-host]")
    if (arrivalsHost) {
      const stopName = this.busStopGroupName(group) || name
      arrivalsHost.innerHTML = this.renderBusArrivals([], stopName, { loading: true, platform })
      await this.hydrateBusArrivals(arrivalsHost, feature, routeId, stopName, group.routes || [], group)
    }
  }

  highlightBusStopGroup(latlng) {
    if (!this.map || !window.L) return
    if (this.busStopGroupMarker) this.busStopGroupMarker.remove()
    this.busStopGroupMarker = window.L.circleMarker(latlng, {
      radius: 11,
      color: "#2563eb",
      weight: 3,
      fillColor: "#2563eb",
      fillOpacity: 0.18,
      interactive: false
    }).addTo(this.map)
  }

  clearBusStopGroupHighlight() {
    this.busStopGroupMarker?.remove()
    this.busStopGroupMarker = null
    this.clearBusStopGroupMarkers()
  }

  compassLabel(bearing) {
    const keys = [ "n", "ne", "e", "se", "s", "sw", "w", "nw" ]
    const index = Math.round((((Number(bearing) || 0) % 360) / 45)) % 8
    return this.t(`bus.compass.${keys[index]}`)
  }

  async hydrateBusArrivals(host, feature, routeId, stationName, throughRoutes = [], stopGroup = null) {
    if (!host) return
    const name = stationName || feature?.properties?.name || host.dataset.name || feature?.properties?.ref || ""
    const stopUid = feature?.properties?.ref || host.dataset.ref
    const route = this.findRoute(routeId)
    const cityId = route?.city_id || feature?.properties?.city_id
    if (!stopUid || !cityId) {
      host.innerHTML = this.renderBusArrivals([], name, { error: false })
      return
    }

    try {
      const params = new URLSearchParams({ city_id: cityId, stop_uid: stopUid })
      const stopName = feature?.properties?.name || stationName
      if (stopName) {
        const peers = (throughRoutes || []).map((entry) => this.findRoute(entry.id) || entry)
        const routeNames = [ ...new Set([ route?.ref, ...peers.map((peer) => peer?.ref) ].filter(Boolean)) ]
        const featureCities = Array.isArray(feature?.properties?.city_ids) ? feature.properties.city_ids : []
        const cityIds = [ ...new Set([
          ...peers.map((peer) => peer?.city_id),
          ...featureCities
        ].filter((id) => id && id !== cityId)) ]
        params.set("stop_name", stopName)
        params.set("route_names", routeNames.join(","))
        if (cityIds.length) params.set("city_ids", cityIds.join(","))
      }
      if (stopGroup?.stop_uids?.length) params.set("stop_uids", stopGroup.stop_uids.join(","))
      const response = await fetch(`/api/bus_arrivals?${params}`)
      if (!response.ok) {
        host.innerHTML = this.renderBusArrivals([], name, { error: true })
        return
      }
      const data = await response.json()
      const arrivals = Array.isArray(data.arrivals) ? data.arrivals : []
      const platform = this.busStopGroupPlatform(stopGroup)
      // Prefer empty/no-data over a hard error when the feed answered — buses
      // and routes may already be visible; "could not load" is misleading.
      host.innerHTML = this.renderBusArrivals(arrivals, name, {
        error: false,
        platform
      })
    } catch (error) {
      console.warn("Failed to load bus arrivals", error)
      host.innerHTML = this.renderBusArrivals([], name, {
        error: true,
        platform: this.busStopGroupPlatform(stopGroup)
      })
    }
  }

  async lookupBusThroughRoutes(feature, routeId, sink = null) {
    await this.ensureBusManifest()
    const route = this.findRoute(routeId)
    const current = this.busRouteChipEntry(route) || (routeId ? {
      id: routeId,
      ref: route?.ref || feature?.properties?.line || routeId,
      name: this.routeDisplayName(route) || routeId,
      color: route?.color || feature?.properties?.color
    } : null)

    let matched = []
    const cityId = route?.city_id || feature?.properties?.city_id
    if (cityId) {
      try {
        const coords = feature?.geometry?.coordinates || []
        const params = new URLSearchParams({ city_id: cityId })
        const stationId = feature?.properties?.station_id
        if (stationId) params.set("station_id", stationId)
        if (feature?.properties?.group_id) params.set("group_id", feature.properties.group_id)
        if (feature?.properties?.platform) params.set("platform", feature.properties.platform)
        if (feature?.properties?.name) params.set("name", feature.properties.name)
        if (Number.isFinite(Number(coords[0]))) params.set("lon", String(coords[0]))
        if (Number.isFinite(Number(coords[1]))) params.set("lat", String(coords[1]))

        const response = await fetch(`/api/bus_through_routes?${params}`)
        if (response.ok) {
          const data = await response.json()
          matched = Array.isArray(data.routes) ? data.routes : []
          if (sink) sink.groups = Array.isArray(data.groups) ? data.groups : []
        }
      } catch (error) {
        console.warn("Failed to load bus through-routes", error)
      }
    }

    // Fallback to local index if API unavailable (e.g. offline cache).
    if (matched.length === 0) {
      const index = await this.loadBusStopIndexForRoute(route)
      matched = this.matchBusStopIndexRoutes(index, feature)
    }

    const byId = new Map()
    ;[ current, ...matched ].forEach((entry) => {
      if (!entry?.id) return
      if (!byId.has(entry.id)) byId.set(entry.id, entry)
    })
    return Array.from(byId.values()).sort((left, right) => {
      const leftKey = `${left.ref || ""}\0${left.id}`
      const rightKey = `${right.ref || ""}\0${right.id}`
      return leftKey.localeCompare(rightKey, "zh-Hant")
    })
  }

  busRouteChipEntry(route) {
    if (!route?.id) return null
    return {
      id: route.id,
      ref: route.ref,
      name: this.routeDisplayName(route) || route.name || route.id,
      color: route.color
    }
  }

  matchBusStopIndexRoutes(index, feature) {
    if (!index) return []

    const stationId = feature?.properties?.station_id
    const platform = feature?.properties?.platform
    const platformKey = stationId && platform ? `${stationId}@${platform}` : null
    if (platformKey && Array.isArray(index.stations?.[platformKey])) return index.stations[platformKey]
    if (stationId && Array.isArray(index.stations?.[stationId])) {
      return index.stations[stationId]
    }

    const name = feature?.properties?.name
    const coords = feature?.geometry?.coordinates || []
    const lon = Number(coords[0])
    const lat = Number(coords[1])
    const cluster = this.busStopClusterKey(name, lon, lat)
    const matched = []
    const seen = new Set()

    const pushRoutes = (routes) => {
      ;(routes || []).forEach((route) => {
        if (!route?.id || seen.has(route.id)) return
        seen.add(route.id)
        matched.push(route)
      })
    }

    if (cluster && Array.isArray(index.clusters?.[cluster])) {
      pushRoutes(index.clusters[cluster])
    }

    // Nearby opposite-direction poles often differ at the 4th decimal.
    if (name && Number.isFinite(lat) && Number.isFinite(lon) && index.clusters) {
      const suffix = `|${name}`
      Object.entries(index.clusters).forEach(([ key, routes ]) => {
        if (key === cluster || !key.endsWith(suffix)) return
        const [ keyLat, keyLon ] = key.split("|")
        if (Math.abs(Number(keyLat) - lat) > 0.0006) return
        if (Math.abs(Number(keyLon) - lon) > 0.0006) return
        pushRoutes(routes)
      })
    }

    return matched
  }

  busStopClusterKey(name, lon, lat) {
    if (!name || lon == null || lat == null) return null
    const latKey = Number(lat).toFixed(4)
    const lonKey = Number(lon).toFixed(4)
    return `${latKey}|${lonKey}|${name}`
  }

  async loadBusStopIndexForRoute(route) {
    const url = this.busStopIndexUrlForRoute(route)
    if (!url) return null
    if (this.busStopIndexCache[url]) return this.busStopIndexCache[url]

    this.busStopIndexCache[url] = fetch(url, { cache: "no-cache" })
      .then(async (response) => {
        if (!response.ok) return null
        return response.json()
      })
      .catch((error) => {
        console.warn("Failed to load bus stop index", url, error)
        delete this.busStopIndexCache[url]
        return null
      })

    return this.busStopIndexCache[url]
  }

  busStopIndexUrlForRoute(route) {
    const file = route?.file || route?.url
    if (!file) return null
    const match = String(file).match(/^(\/geojson\/bus\/[^/]+)\//)
    if (!match) return null
    return `${match[1]}/_stop_routes.json`
  }

  renderBusThroughRoutes(routes, currentRouteId) {
    const title = this.escapeHtml(this.t("bus.through_routes"))
    if (!routes || routes.length === 0) {
      return `<div class="bus-through-routes">
        <div class="bus-through-routes__title">${title}</div>
        <div class="bus-through-routes__empty">${this.escapeHtml(this.t("bus.through_routes_empty"))}</div>
      </div>`
    }

    const chips = routes.map((route) => {
      const active = route.id === currentRouteId ? " is-active" : ""
      const known = this.findRoute(route.id) || route
      const label = this.escapeHtml(this.routeShortLabel(known) || route.ref || route.name || route.id)
      const fullName = this.escapeHtml(this.routeDisplayName(known) || route.name || route.ref || route.id)
      const color = this.escapeHtml(route.color || "#64748B")
      const towardList = (this.isEnglishLocale() && route.toward_en) || route.toward
      const towards = Array.isArray(towardList) ? towardList.filter(Boolean) : []
      const towardJoined = towards.join(this.t("list_sep"))
      const intercityRoles = Boolean(route.board || route.alight)
      let towardText = ""
      if (intercityRoles && route.board && route.alight && towardJoined) {
        towardText = this.t("bus.board_and_alight", { toward: towardJoined })
      } else if (intercityRoles && route.board && towardJoined) {
        towardText = this.t("bus.board_toward", { toward: towardJoined })
      } else if (intercityRoles && route.alight && !towardJoined) {
        towardText = this.t("bus.alight_stop")
      } else if (towardJoined) {
        towardText = this.t("bus.stop_group_toward", { toward: towardJoined })
      } else if (route.terminus) {
        towardText = this.t("bus.route_terminus")
      }
      const toward = towardText ? `<span class="bus-through-routes__toward">${this.escapeHtml(towardText)}</span>` : ""
      return `<button type="button" class="bus-through-routes__chip${active}" data-route-preview="${this.escapeHtml(route.id)}" style="--route-color:${color}" title="${fullName}">${label}${toward}</button>`
    }).join("")

    return `<div class="bus-through-routes">
      <div class="bus-through-routes__title">${title}</div>
      <div class="bus-through-routes__list">${chips}</div>
      <div class="bus-through-routes__hint">${this.escapeHtml(this.t("bus.through_routes_hint"))}</div>
    </div>`
  }

  async showBusThroughRoute(routeId) {
    if (!(await this.previewRoute(routeId))) await this.openRouteDetail(routeId)
    else await this.inspectRoute(routeId)
  }

  // Route name / through-route chips open the right-hand inspector on the map.
  handleRoutePreviewClick(event) {
    if (event.defaultPrevented || event.button !== 0) return
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    const link = event.target.closest?.("[data-route-preview]")
    if (!link || !this.element.contains(link)) return
    const routeId = link.dataset.routePreview
    if (!this.mapReady || !this.findRoute(routeId)) return

    event.preventDefault()
    event.stopPropagation()
    if (this.element.classList.contains("map-split-layout--layers-open")) this.closeMobileLayers()
    void this.showBusThroughRoute(routeId)
  }

  async previewRoute(routeId) {
    if (!routeId || !this.mapReady || !this.findRoute(routeId)) return false

    const checkbox = this.checkboxForLayer(routeId)
    if (checkbox) {
      checkbox.checked = true
      await this.toggleLayer({ preventDefault() {}, currentTarget: checkbox, params: { layer: routeId } })
    } else {
      await this.showLayer(routeId, { fitBounds: true })
      if (this.layerVisible[routeId]) {
        this.selectedRouteId = routeId
        this.syncRouteSelectionUI()
        this.applyRouteEmphasis()
      }
    }

    return Boolean(this.layerVisible[routeId])
  }

  renderStationBoard(stops, stationName, { loading } = {}) {
    const title = this.escapeHtml(this.t("explore.board_title", { name: stationName || "" }))
    const controls = this.renderStationBoardControls()
    let body = ""
    if (loading && (!stops || stops.length === 0)) {
      body = `<div class="station-board__empty">${this.escapeHtml(this.t("explore.board_loading"))}</div>`
    } else if (!stops || stops.length === 0) {
      body = `<div class="station-board__empty">${this.escapeHtml(this.t("explore.board_empty"))}</div>`
    } else {
      const items = stops.map((row) => {
        const train = row.train_number || ""
        const dest = row.destination_name ? `${train ? " " : ""}→ ${row.destination_name}` : ""
        const label = `${train}${dest}`.trim() || row.route_name || row.route_id
        const note = row.source === "headway_estimate" ? ` ${this.t("explore.board_headway")}` : ""
        const followMinutes = row.departure_minutes ?? row.arrival_minutes ?? ""
        return `<button type="button" class="station-board__row" data-follow-trip="${this.escapeHtml(row.id)}" data-follow-train="${this.escapeHtml(row.train_number || "")}" data-follow-route="${this.escapeHtml(row.route_id)}" data-follow-dest="${this.escapeHtml(row.destination_name || "")}" data-follow-minutes="${this.escapeHtml(String(followMinutes))}">
          <span class="station-board__time">${this.escapeHtml(row.arrival || "—")}</span>
          <span class="station-board__time">${this.escapeHtml(row.departure || "—")}</span>
          <span>${this.escapeHtml(label)}${this.escapeHtml(note)}</span>
        </button>`
      }).join("")
      body = `<div class="station-board__cols station-board__cols--head">
        <span>${this.escapeHtml(this.t("explore.board_arrival"))}</span>
        <span>${this.escapeHtml(this.t("explore.board_departure"))}</span>
        <span>${this.escapeHtml(this.t("explore.board_train"))}</span>
      </div>
      ${items}`
    }

    return `<div class="station-board">
      <div class="station-board__title">${title}</div>
      ${controls}
      ${body}
    </div>`
  }

  stationBoardFetchKey(ref, routeId) {
    return `${routeId || ""}:${ref || ""}`
  }

  async fetchStationBoard(ref, routeId) {
    this.ensureStationBoardClock()
    let at = this.stationBoardAtIso()
    if (!at) at = new Date().toISOString()
    if (!ref) return []

    const fetchKey = this.stationBoardFetchKey(ref, routeId)
    const controllers = this.stationBoardFetchControllers || new Map()
    this.stationBoardFetchControllers = controllers
    controllers.get(fetchKey)?.abort()

    const controller = new AbortController()
    controllers.set(fetchKey, controller)
    const { signal } = controller
    const params = new URLSearchParams({ at, ref })
    const period = this.boardPeriodSpec()
    if (period.from != null && period.until != null) {
      params.set("from", String(period.from))
      params.set("until", String(period.until))
    }
    const routeIds = [ ...this.stationBoardRouteIds(routeId), ...this.visibleRouteLayerIds().flatMap((id) => this.stationBoardRouteIds(id)) ]
      .filter(Boolean)
    Array.from(new Set(routeIds)).forEach((id) => params.append("route_ids[]", id))

    try {
      const response = await fetch(`/api/station_boards?${params}`, { signal })
      if (!response.ok) return this.stationBoardRows(ref, routeId)
      const data = await response.json()
      return Array.isArray(data.stops) ? data.stops : []
    } catch (error) {
      if (error?.name === "AbortError") return null
      return this.stationBoardRows(ref, routeId)
    } finally {
      if (controllers.get(fetchKey) === controller) controllers.delete(fetchKey)
    }
  }

  async hydrateStationBoard(root, ref, routeId, name) {
    const host = root?.querySelector?.("[data-station-board]") || (root?.hasAttribute?.("data-station-board") ? root : null)
    if (!host || !ref) return

    const stationName = name || host.dataset.name || ref
    const fallback = this.stationBoardRows(ref, routeId)
    if (fallback.length > 0) {
      host.innerHTML = this.renderStationBoard(fallback, stationName)
      this.bindStationBoardActions(host)
      // The local snapshot is the board's source of truth; the server only
      // fills in for lines whose snapshot has no timetable trips.
      if (this.stationBoardRouteIds(routeId).every((id) => this.snapshotHasTrips(id))) return
    }

    // Prefer local snapshot when the server has nothing (ferry / headway lines).
    if (fallback.length === 0) {
      await this.ensureScheduleSnapshots(this.stationBoardRouteIds(routeId))
    }

    const stops = await this.fetchStationBoard(ref, routeId)
    if (stops == null) return

    const local = this.stationBoardRows(ref, routeId)
    const rows = stops.length > 0 ? stops : (local.length > 0 ? local : fallback)
    // Fetch finished — never leave the board stuck on 「載入時刻表…」.
    host.innerHTML = this.renderStationBoard(rows, stationName)
    this.bindStationBoardActions(host)
  }

  stationBoardHtml(ref, routeId, stationName) {
    return this.renderStationBoard(this.stationBoardRows(ref, routeId), stationName || ref)
  }

  bindStationBoardActions(root) {
    if (!root) return

    const dateInput = root.querySelector("[data-board-date]")
    if (dateInput && !dateInput._bound) {
      dateInput._bound = true
      dateInput.addEventListener("change", (event) => {
        event.stopPropagation()
        const value = event.currentTarget.value
        if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return
        this.stationBoardDate = value
        if (this.stationBoardPeriod === "upcoming") {
          const minutes = Number.isFinite(this.stationBoardMinutes) ? this.stationBoardMinutes : 9 * 60
          const match = BOARD_PERIODS.find((item) => item.from != null && minutes >= item.from && minutes < item.until)
          this.stationBoardPeriod = match?.id || "morning"
        }
        this.reloadOpenStationBoards()
      })
      dateInput.addEventListener("mousedown", (event) => event.stopPropagation())
    }

    const timeInput = root.querySelector("[data-board-time]")
    if (timeInput && !timeInput._bound) {
      timeInput._bound = true
      timeInput.addEventListener("change", (event) => {
        event.stopPropagation()
        const minutes = this.parseBoardTimeInput(event.currentTarget.value)
        if (!Number.isFinite(minutes)) return
        this.stationBoardMinutes = minutes
        this.stationBoardPeriod = "upcoming"
        this.reloadOpenStationBoards()
      })
      timeInput.addEventListener("mousedown", (event) => event.stopPropagation())
    }

    root.querySelectorAll("[data-board-period]").forEach((button) => {
      if (button._bound) return
      button._bound = true
      button.addEventListener("click", (event) => {
        event.preventDefault()
        event.stopPropagation()
        const periodId = button.dataset.boardPeriod
        const spec = BOARD_PERIODS.find((item) => item.id === periodId)
        if (!spec) return
        this.stationBoardPeriod = spec.id
        if (spec.jump != null) this.stationBoardMinutes = spec.jump
        if (spec.id === "upcoming") this.syncStationBoardClockFromSimulation()
        this.reloadOpenStationBoards()
      })
    })

    root.querySelectorAll("[data-follow-trip]").forEach((button) => {
      if (button._bound) return
      button._bound = true
      button.addEventListener("click", (event) => {
        event.preventDefault()
        event.stopPropagation()
        this.followTripFromBoard(
          button.dataset.followTrip,
          button.dataset.followTrain,
          button.dataset.followRoute,
          button.dataset.followMinutes,
          button.dataset.followDest
        )
      })
    })
  }

  scheduleOpenStationBoardRefresh() {
    const hasBoard = document.querySelector("[data-station-board]")
    if (!hasBoard) return
    if (this.stationBoardPeriod && this.stationBoardPeriod !== "upcoming") return
    if (this.stationBoardRefreshTimer) clearTimeout(this.stationBoardRefreshTimer)
    this.stationBoardRefreshTimer = setTimeout(() => {
      this.stationBoardRefreshTimer = null
      this.syncStationBoardClockFromSimulation()
      this.reloadOpenStationBoards()
    }, this.simulationPlaying ? 2500 : 350)
  }

  syncStationBoardClockFromSimulation() {
    if (this.stationBoardPeriod && this.stationBoardPeriod !== "upcoming") return
    this.stationBoardDate = this.taipeiDateString(this.simulationAt)
    this.stationBoardMinutes = this.minutesSinceMidnightFromIso(this.simulationAt)
  }

  async reloadOpenStationBoards() {
    const hosts = Array.from(document.querySelectorAll("[data-station-board]"))
      .filter((host) => host.dataset.busBoard !== "1")
      .filter((host) => {
        const panel = host.closest(".map-station-board-panel")
        return !(panel && panel.hidden)
      })

    for (const host of hosts) {
      const root = host.closest(".map-station-board-panel, .leaflet-popup") || host
      await this.hydrateStationBoard(root, host.dataset.ref, host.dataset.route, host.dataset.name)
    }
  }

  stationBoardClockMatchesSimulation() {
    this.ensureStationBoardClock()
    if (this.stationBoardPeriod && this.stationBoardPeriod !== "upcoming") return false
    if (this.stationBoardDate !== this.taipeiDateString(this.simulationAt)) return false
    const simMinutes = this.minutesSinceMidnightFromIso(this.simulationAt)
    return Number.isFinite(simMinutes) && Math.abs(simMinutes - this.stationBoardMinutes) <= 2
  }

  jumpScrubberToBoardTime(minutes) {
    this.ensureStationBoardClock()
    const iso = this.taipeiIsoFromDateAndMinutes(this.stationBoardDate, minutes)
    if (!iso) return
    const scrubberEl = document.querySelector("[data-controller~='time-scrubber']")
    const scrubber = scrubberEl
      ? this.application.getControllerForElementAndIdentifier(scrubberEl, "time-scrubber")
      : null
    if (scrubber?.setFromIso) scrubber.setFromIso(iso)
    else this.simulationAt = iso
  }

  openBusStopPanel(feature, routeId, name) {
    const panel = this.stationBoardEl
    if (!panel) return

    const tabTimetable = this.escapeHtml(this.t("explore.tab_timetable"))
    const tabInfo = this.escapeHtml(this.t("explore.tab_station_info"))
    const platformLabel = (this.isEnglishLocale() && feature?.properties?.platform_en) || feature?.properties?.platform

    panel.innerHTML = `
      <div class="map-float-panel__head">
        <strong>${this.escapeHtml(name || feature?.properties?.ref || "")}${this.platformBadgeHtml(platformLabel)}</strong>
        <div class="map-float-panel__head-actions">
          <button type="button" class="map-float-panel__text-action" data-street-view-open>${this.escapeHtml(this.t("explore.street_view"))}</button>
          <button type="button" class="map-float-panel__close" data-station-board-close>&times;</button>
        </div>
      </div>
      <div class="bus-stop-groups" data-bus-stop-groups hidden></div>
      <div class="station-panel__tabs" role="tablist">
        <button type="button" class="station-panel__tab is-active" role="tab" aria-selected="true" data-station-tab="timetable">${tabTimetable}</button>
        <button type="button" class="station-panel__tab" role="tab" aria-selected="false" data-station-tab="info">${tabInfo}</button>
      </div>
      <div class="station-panel__pane" data-station-pane="timetable">
        ${this.busArrivalsShell(feature, routeId, name)}
      </div>
      <div class="station-panel__pane" data-station-pane="info" hidden>
        ${this.busStopInfoHtml(feature, routeId, name)}
        ${this.busThroughRoutesShell(feature, routeId)}
      </div>
    `
    panel.querySelector("[data-station-board-close]")?.addEventListener("click", () => {
      panel.hidden = true
      this.clearBusStopGroupHighlight()
    })
    panel.querySelector("[data-street-view-open]")?.addEventListener("click", () => {
      this.openStreetViewFromStation({ feature, routeId, ref: feature?.properties?.ref, name, title: name })
    })
    this.bindStationPanelTabs(panel)
    this.hydrateBusStopPopup(panel, feature, routeId, name)
  }

  openAirportBoard({ routeId, ref, name, feature = null }) {
    this.ensureExploreUi()
    const panel = this.stationBoardEl
    if (!panel) return
    panel.hidden = false
    this.clearBusStopGroupHighlight()

    const route = this.findRoute(routeId)
    const airportCode = feature?.properties?.airport_code ||
      feature?.properties?.ref ||
      ref ||
      ""
    const routeName = this.routeDisplayName(route) || feature?.properties?.line || ""
    const tabInfo = this.escapeHtml(this.t("explore.tab_airport_info"))

    panel.innerHTML = `
      <div class="map-float-panel__head">
        <strong>${this.escapeHtml(name || airportCode || "")}</strong>
        <div class="map-float-panel__head-actions">
          <button type="button" class="map-float-panel__text-action" data-street-view-open>${this.escapeHtml(this.t("explore.street_view"))}</button>
          <button type="button" class="map-float-panel__close" data-station-board-close>&times;</button>
        </div>
      </div>
      <div class="station-panel__tabs" role="tablist">
        <button type="button" class="station-panel__tab is-active" role="tab" aria-selected="true" data-station-tab="info">${tabInfo}</button>
      </div>
      <div class="station-panel__pane" data-station-pane="info">
        <div class="airport-panel" data-airport-panel data-ref="${this.escapeHtml(ref || "")}" data-route="${this.escapeHtml(routeId || "")}">
          <p class="airport-panel__kind">${this.escapeHtml(this.t("explore.airport_kind"))}</p>
          ${airportCode ? `<p class="airport-panel__code">${this.escapeHtml(this.t("explore.airport_code", { code: airportCode }))}</p>` : ""}
          ${routeName ? `<p class="airport-panel__route">${this.escapeHtml(this.t("explore.airport_route", { name: routeName }))}</p>` : ""}
          <p class="airport-panel__hint">${this.escapeHtml(this.t("explore.airport_flights_hint"))}</p>
        </div>
      </div>
    `
    panel.querySelector("[data-station-board-close]")?.addEventListener("click", () => {
      panel.hidden = true
    })
    panel.querySelector("[data-street-view-open]")?.addEventListener("click", () => {
      this.openStreetViewFromStation({ routeId, ref, name, title: name })
    })
  }

  openStationBoard({ routeId, ref, name }) {
    this.ensureExploreUi()
    const panel = this.stationBoardEl
    if (!panel) return
    panel.hidden = false
    this.clearBusStopGroupHighlight()

    if (this.routeIsFlight(routeId)) {
      this.openAirportBoard({ routeId, ref, name })
      return
    }

    const tabTimetable = this.escapeHtml(this.t("explore.tab_timetable"))
    const tabInfo = this.escapeHtml(this.t("explore.tab_station_info"))

    if (this.routeIsBus(routeId)) {
      const feature = this.busStopFeatureForRef(routeId, ref) || {
        properties: { ref, name, station_id: null },
        geometry: { coordinates: this.stationCoordsByRouteRef[routeId]?.[ref]
          ? [ this.stationCoordsByRouteRef[routeId][ref].lng, this.stationCoordsByRouteRef[routeId][ref].lat ]
          : [] }
      }
      this.openBusStopPanel(feature, routeId, name)
      return
    }

    panel.innerHTML = `
      <div class="map-float-panel__head">
        <strong>${this.escapeHtml(name || ref || "")}</strong>
        <div class="map-float-panel__head-actions">
          <button type="button" class="map-float-panel__text-action" data-street-view-open>${this.escapeHtml(this.t("explore.street_view"))}</button>
          <button type="button" class="map-float-panel__close" data-station-board-close>&times;</button>
        </div>
      </div>
      <div class="station-panel__tabs" role="tablist">
        <button type="button" class="station-panel__tab is-active" role="tab" aria-selected="true" data-station-tab="timetable">${tabTimetable}</button>
        <button type="button" class="station-panel__tab" role="tab" aria-selected="false" data-station-tab="info">${tabInfo}</button>
      </div>
      <div class="station-panel__pane" data-station-pane="timetable">
        ${this.stationBoardShell(ref, routeId, name)}
      </div>
      <div class="station-panel__pane" data-station-pane="info" hidden>
        <div data-station-info-host data-ref="${this.escapeHtml(ref || "")}" data-route="${this.escapeHtml(routeId || "")}" data-name="${this.escapeHtml(name || "")}">
          ${this.renderStationInfo([], name, { loading: true })}
        </div>
      </div>
    `
    panel.querySelector("[data-station-board-close]")?.addEventListener("click", () => {
      panel.hidden = true
    })
    panel.querySelector("[data-street-view-open]")?.addEventListener("click", () => {
      this.openStreetViewFromStation({ routeId, ref, name, title: name })
    })
    this.bindStationPanelTabs(panel)
    this.hydrateStationBoard(panel, ref, routeId, name)
    this.hydrateStationInfo(panel, ref, routeId, name)
  }

  bindStationPanelTabs(panel) {
    if (!panel) return
    const tabs = Array.from(panel.querySelectorAll("[data-station-tab]"))
    const panes = Array.from(panel.querySelectorAll("[data-station-pane]"))
    tabs.forEach((tab) => {
      tab.addEventListener("click", () => {
        const id = tab.dataset.stationTab
        tabs.forEach((item) => {
          const active = item === tab
          item.classList.toggle("is-active", active)
          item.setAttribute("aria-selected", active ? "true" : "false")
        })
        panes.forEach((pane) => {
          pane.hidden = pane.dataset.stationPane !== id
        })
      })
    })
  }

  renderStationInfo(exits, stationName, { loading, error, accessibility, facilities } = {}) {
    const title = this.escapeHtml(this.t("explore.station_info_title", { name: stationName || "" }))
    let body = ""
    if (loading) {
      body = `<div class="station-board__empty">${this.escapeHtml(this.t("explore.station_info_loading"))}</div>`
    } else if (error) {
      body = `<div class="station-board__empty">${this.escapeHtml(this.t("explore.station_info_error"))}</div>`
    } else if ((!exits || exits.length === 0) && (!facilities || facilities.length === 0)) {
      body = `<div class="station-board__empty">${this.escapeHtml(this.t("explore.station_info_empty"))}</div>`
    } else {
      const accessBits = []
      if (accessibility?.elevator || accessibility?.facility_elevator) accessBits.push(this.t("explore.access_elevator"))
      if (accessibility?.escalator) accessBits.push(this.t("explore.access_escalator"))
      if (accessibility?.stair) accessBits.push(this.t("explore.access_stair"))
      if (accessibility?.toilet) accessBits.push(this.t("explore.facility_toilet"))
      if (accessibility?.information) accessBits.push(this.t("explore.facility_information"))
      const accessHtml = accessBits.length
        ? `<div class="station-info__access">${accessBits.map((label) => `<span class="station-info__chip">${this.escapeHtml(label)}</span>`).join("")}</div>`
        : ""

      const exitItems = (exits || []).map((exit) => {
        const flags = []
        if (exit.elevator) flags.push(this.t("explore.access_elevator"))
        if (exit.escalator) flags.push(this.t("explore.access_escalator"))
        if (exit.stair) flags.push(this.t("explore.access_stair"))
        const meta = [ exit.location, flags.join(" · ") ].filter(Boolean).join(" · ")
        return `<div class="station-info__exit">
          <div class="station-info__exit-name">${this.escapeHtml(exit.name || exit.exit_id || "")}</div>
          ${meta ? `<div class="station-info__exit-meta">${this.escapeHtml(meta)}</div>` : ""}
        </div>`
      }).join("")

      const facilityHtml = (facilities || []).map((group) => {
        const label = this.escapeHtml(this.facilityKindLabel(group.kind))
        const items = (group.items || []).map((item) => {
          const text = [ item.floor, item.description ].filter(Boolean).join(" · ")
          return `<div class="station-info__exit-meta">${this.escapeHtml(text)}</div>`
        }).join("")
        return `<div class="station-info__facility">
          <div class="station-info__exit-name">${label}</div>
          ${items}
        </div>`
      }).join("")

      body = `${accessHtml}
        ${exitItems ? `<div class="station-info__exits">${exitItems}</div>` : ""}
        ${facilityHtml ? `<div class="station-info__facilities">${facilityHtml}</div>` : ""}`
    }

    return `<div class="station-info">
      <div class="station-board__title">${title}</div>
      ${body}
    </div>`
  }

  async hydrateStationInfo(root, ref, routeId, name) {
    const host = root?.querySelector?.("[data-station-info-host]") || null
    if (!host || !ref) return

    const stationName = name || host.dataset.name || ref
    try {
      const params = new URLSearchParams({ ref })
      if (routeId) params.set("route_id", routeId)
      const response = await fetch(`/api/station_infos?${params}`)
      if (!response.ok) {
        host.innerHTML = this.renderStationInfo([], stationName, { error: true })
        return
      }
      const data = await response.json()
      const exits = Array.isArray(data.exits) ? data.exits : []
      const facilities = Array.isArray(data.facilities) ? data.facilities : []
      host.innerHTML = this.renderStationInfo(exits, stationName, {
        error: Boolean(data.error) && exits.length === 0 && facilities.length === 0,
        accessibility: data.accessibility,
        facilities
      })
    } catch (error) {
      console.warn("Failed to load station info", error)
      host.innerHTML = this.renderStationInfo([], stationName, { error: true })
    }
  }

  facilityKindLabel(kind) {
    const key = `explore.facility_${kind}`
    const label = this.t(key)
    return label === key ? kind : label
  }

  busStopFeatureForRef(routeId, ref) {
    const route = this.findRoute(routeId)
    const file = route?.file || route?.url
    const data = file ? this.geoJSONDataByUrl[file] : null
    if (!data) return null

    return (data.features || []).find((feature) => (
      feature.properties?.feature_type === "station" &&
      String(feature.properties?.ref) === String(ref)
    )) || null
  }

  followTripFromBoard(tripId, trainNumber, routeId, minutes, destinationName = null) {
    const parsedMinutes = Number.parseFloat(minutes)
    // Upcoming rows are already running or about to depart: follow in place and
    // let the pending follow adopt the train. Only browsing another time jumps.
    if (Number.isFinite(parsedMinutes) && !this.stationBoardClockMatchesSimulation()) {
      this.jumpScrubberToBoardTime(parsedMinutes)
    }

    const marker = this.findVehicleMarkerForBoardFollow({
      tripId,
      trainNumber,
      routeId,
      minutes: parsedMinutes,
      destinationName
    })
    if (marker) {
      this.startFollowingVehicle(marker._vehicleData, marker)
      return
    }

    this.pendingFollowTripId = tripId || null
    this.pendingFollowTrainNumber = trainNumber || null
    this.pendingFollowRouteId = routeId || null
    this.pendingFollowDestination = destinationName || null
    this.pendingFollowMinutes = Number.isFinite(parsedMinutes) ? parsedMinutes : null
    const routesToShow = this.stationBoardRouteIds(routeId)
    routesToShow.forEach((id) => {
      if (id && !this.layerVisible[id]) {
        this.setRouteLayersVisible([ id ], true, { fitBounds: false })
      }
    })
    this.tryAdoptPendingFollowVehicle()
  }

  findVehicleMarkerForBoardFollow({ tripId, trainNumber, routeId, minutes, destinationName }) {
    const routeIds = new Set(this.stationBoardRouteIds(routeId))
    const dest = String(destinationName || "").trim()

    return Object.values(this.vehicleMarkersById).find((item) => {
      const data = item._vehicleData
      if (!data) return false
      if (tripId && String(data.id) === String(tripId)) return true
      if (trainNumber && String(data.train_number || "") === String(trainNumber)) return true

      // Metro station-timetable vehicles use soft ids, not trip:* ids. Match by
      // route + destination + clock so board rows can still start following.
      if (!dest || routeIds.size === 0) return false
      if (!routeIds.has(String(data.route_id || ""))) return false
      if (String(data.destination_name || "").trim() !== dest) return false
      if (!Number.isFinite(minutes)) return true

      const candidates = [
        data.motion_departure_minutes,
        data.departure_minutes,
        data.arrival_minutes,
        data.motion_arrival_minutes
      ].map((value) => Number(value)).filter(Number.isFinite)
      return candidates.some((value) => Math.abs(value - minutes) <= 8)
    }) || null
  }

  readShareParams() {
    const params = new URLSearchParams(window.location.search)
    const routes = String(params.get("routes") || "").split(",").map((id) => id.trim()).filter(Boolean)
    const busGroups = String(params.get("bus") || "").split(",").map((id) => id.trim()).filter(Boolean)
    const lat = Number.parseFloat(params.get("lat"))
    const lng = Number.parseFloat(params.get("lng"))
    const z = Number.parseFloat(params.get("z"))
    return {
      lat: Number.isFinite(lat) ? lat : null,
      lng: Number.isFinite(lng) ? lng : null,
      z: Number.isFinite(z) ? z : null,
      at: this.parseShareAt(params.get("at")),
      routes,
      busGroups,
      follow: params.get("follow")
    }
  }

  // Accepts ISO timestamps; values without an offset are Taipei wall-clock.
  parseShareAt(value) {
    const raw = String(value || "").trim()
    if (!raw) return null
    const zoned = /([zZ]|[+-]\d{2}:?\d{2})$/.test(raw) ? raw : `${raw}+08:00`
    const date = new Date(zoned)
    return Number.isNaN(date.getTime()) ? null : date.toISOString()
  }

  async applyShareParams() {
    const share = this.pendingShare
    if (!share) return

    this.applyingShare = true
    try {
      if (Number.isFinite(share.lat) && Number.isFinite(share.lng) && this.map) {
        this.map.setView([ share.lat, share.lng ], share.z || this.map.getZoom(), { animate: false })
      }
      if (share.follow) {
        const isTrip = share.follow.startsWith("trip:")
        this.pendingFollowTripId = isTrip ? share.follow : null
        this.pendingFollowTrainNumber = isTrip ? null : share.follow
        this.tryAdoptPendingFollowVehicle()
      }
    } finally {
      this.applyingShare = false
    }
  }

  setScrubberAt(iso) {
    const scrubberEl = document.querySelector("[data-controller~='time-scrubber']")
    const scrubber = scrubberEl
      ? this.application.getControllerForElementAndIdentifier(scrubberEl, "time-scrubber")
      : null
    if (scrubber?.setFromIso) {
      scrubber.setFromIso(iso)
      return
    }
    this.simulationAt = iso
  }

  scheduleShareUrlUpdate() {
    if (this.applyingShare || this.booting || this.suppressShareUrl) return
    if (this.shareTimer) clearTimeout(this.shareTimer)
    this.shareTimer = setTimeout(() => this.writeShareUrl(), 400)
  }

  writeShareUrl() {
    if (!this.map || this.applyingShare || this.suppressShareUrl) return
    this.persistMapCamera()
    this.persistLayerState()
    const next = this.shareUrlPath()
    const current = `${window.location.pathname}${window.location.search}`
    if (next !== current) window.history.replaceState({}, "", next)
  }

  // Session-scoped so a language toggle reload keeps checked routes / follow.
  // URL share params still win when present (copied links).
  persistLayerState() {
    if (!this.mapReady || this.booting || this.applyingShare) return

    try {
      const encoded = this.encodeShareLayers({ uncapped: true })
      const follow = String(this.followedTrainNumber || "").trim() || this.followedVehicleKey || null
      window.sessionStorage?.setItem(MAP_LAYER_STATE_STORAGE_KEY, JSON.stringify({
        routes: encoded.routes,
        busGroups: encoded.busGroups,
        selectedRouteId: this.selectedRouteId || null,
        transportMode: this.transportMode || null,
        follow
      }))
    } catch (_error) {
      // ignore quota / private-mode failures
    }
  }

  readStoredLayerState() {
    try {
      const raw = window.sessionStorage?.getItem(MAP_LAYER_STATE_STORAGE_KEY)
      const parsed = raw ? JSON.parse(raw) : null
      if (!parsed || typeof parsed !== "object") return null
      return {
        routes: Array.isArray(parsed.routes) ? parsed.routes.filter(Boolean) : [],
        busGroups: Array.isArray(parsed.busGroups) ? parsed.busGroups.filter(Boolean) : [],
        selectedRouteId: parsed.selectedRouteId ? String(parsed.selectedRouteId) : null,
        transportMode: TRANSPORT_MODES.includes(parsed.transportMode) ? parsed.transportMode : null,
        follow: parsed.follow ? String(parsed.follow) : null
      }
    } catch (_error) {
      return null
    }
  }

  mergeStoredLayerStateIntoShare() {
    // Only replay after a language-toggle reload — not on a fresh visit or
    // ?route= / share deep link (URL params still win when present).
    let localeReload = false
    try {
      localeReload = window.sessionStorage?.getItem(MAP_LOCALE_RELOAD_FLAG) === "1"
      if (localeReload) window.sessionStorage.removeItem(MAP_LOCALE_RELOAD_FLAG)
    } catch (_error) {
      localeReload = false
    }
    if (!localeReload) return

    const stored = this.readStoredLayerState()
    if (!stored) return

    const share = this.pendingShare || {}
    const hasUrlLayers = (share.routes?.length || 0) > 0 || (share.busGroups?.length || 0) > 0
    this.pendingShare = {
      ...share,
      routes: hasUrlLayers ? share.routes : stored.routes,
      busGroups: hasUrlLayers ? share.busGroups : stored.busGroups,
      follow: share.follow || stored.follow || null
    }
    this.pendingRestoreSelectedRouteId = !this.initialRouteIdValue && !new URLSearchParams(window.location.search).get("route")
      ? stored.selectedRouteId
      : null
  }

  async restoreSelectedRouteAfterBoot() {
    const routeId = this.pendingRestoreSelectedRouteId
    this.pendingRestoreSelectedRouteId = null
    if (!routeId || !this.findRoute(routeId)) return
    if (this.selectedRouteId === routeId) return

    try {
      await this.inspectRoute(routeId)
    } catch (_error) {
      // ignore — layer restore already succeeded
    }
  }

  // The live address bar only keeps the viewport; simulation time, visible
  // routes and the followed vehicle go into copied share links only.
  shareUrlPath({ share = false } = {}) {
    const center = this.map.getCenter()
    const params = new URLSearchParams(window.location.search)
    params.delete("at")
    params.delete("route")
    if (share && this.simulationAt) {
      const at = new Date(this.simulationAt)
      if (!Number.isNaN(at.getTime())) {
        at.setUTCSeconds(0, 0)
        params.set("at", at.toISOString().replace(/\.000Z$/, "Z"))
      }
    }
    if (center) {
      params.set("lat", center.lat.toFixed(5))
      params.set("lng", center.lng.toFixed(5))
    }
    params.set("z", String(Math.round((this.map.getZoom() ?? 11) * 10) / 10))

    params.delete("bus")
    params.delete("routes")
    params.delete("follow")
    if (share) {
      const encoded = this.encodeShareLayers()
      if (encoded.busGroups.length) params.set("bus", encoded.busGroups.join(","))
      if (encoded.routes.length) params.set("routes", encoded.routes.join(","))

      const follow = String(this.followedTrainNumber || "").trim() || this.followedVehicleKey
      if (follow) params.set("follow", follow)
    }

    // Stay on /plan when planning; never rewrite that path to / or /bus.
    const path = this.pageModeFromPath() === "plan" ? "/plan" : this.transportModePath()
    const query = params.toString()
    return query ? `${path}?${query}` : path
  }

  encodeShareLayers({ uncapped = false } = {}) {
    const visible = this.visibleRouteLayerIds()
    const coveredBusIds = new Set()
    const busGroups = []

    const candidateGroups = [
      "GreaterTaipei",
      ...Array.from(new Set(
        (this.routesManifest?.bus || [])
          .map((route) => route?.city_id)
          .filter((cityId) => cityId && cityId !== "Taipei" && cityId !== "NewTaipei")
      )).sort()
    ]

    candidateGroups.forEach((group) => {
      const ids = this.routeIdsForBusGroup(group)
      if (ids.length === 0) return
      if (!ids.every((routeId) => this.layerVisible[routeId])) return
      busGroups.push(group)
      ids.forEach((routeId) => coveredBusIds.add(routeId))
    })

    const routes = []
    visible.forEach((routeId) => {
      const route = this.findRoute(routeId)
      if (route?.city_id && coveredBusIds.has(routeId)) return
      routes.push(routeId)
    })

    // Never dump thousands of bus ids into the address bar; session restore
    // may keep the full list so a locale toggle does not drop checked routes.
    const rail = routes.filter((routeId) => !this.findRoute(routeId)?.city_id)
    const bus = routes.filter((routeId) => this.findRoute(routeId)?.city_id)
    return {
      busGroups,
      routes: uncapped ? [ ...rail, ...bus ] : [ ...rail, ...bus.slice(0, BUS_SHARE_ROUTE_CAP) ]
    }
  }

  toggleStreetViewPickMode() {
    this.setStreetViewPickMode(!this.streetViewPickMode)
  }

  setStreetViewPickMode(enabled) {
    if (enabled && this.itineraryPickField) this.endItineraryMapPick({ silent: true })

    const next = !!enabled
    this.streetViewPickMode = next
    this.map?.getContainer()?.classList.toggle("map--street-view-pick", next)

    if (next) {
      this.beginStreetViewMapPick()
    } else {
      this.endStreetViewMapPick()
      this.clearStreetViewPickNote()
    }
    this.syncExploreToolState()
  }

  beginStreetViewMapPick() {
    if (!this.map || this._onStreetViewPickDomClick) return

    if (this.element.classList.contains("map-split-layout--layers-open")) {
      this.closeMobileLayers()
    }

    // Capture-phase so route lines (bubblingMouseEvents=false) still count.
    if (this.onStationCanvasClick) {
      this.map.getContainer().removeEventListener("click", this.onStationCanvasClick, true)
    }
    this._onStreetViewPickDomClick = (domEvent) => this.handleStreetViewMapDomClick(domEvent)
    this.map.getContainer().addEventListener("click", this._onStreetViewPickDomClick, true)
  }

  handleStreetViewMapDomClick(event) {
    if (!this.streetViewPickMode || !this.map) return
    if (event.target?.closest?.(".leaflet-control, .leaflet-popup, .map-float-panel, .map-mobile-toolbar, .map-explore-tools, .map-top-controls")) {
      return
    }

    const latlng = this.map.mouseEventToLatLng(event)
    event.preventDefault()
    event.stopImmediatePropagation()
    this.setStreetViewPickMode(false)
    this.openStreetView({ lat: latlng.lat, lng: latlng.lng })
  }

  endStreetViewMapPick() {
    const container = this.map?.getContainer?.()
    if (this._onStreetViewPickDomClick && container) {
      container.removeEventListener("click", this._onStreetViewPickDomClick, true)
      this._onStreetViewPickDomClick = null
    }
    if (this._onStreetViewPickClick) {
      this.map?.off("click", this._onStreetViewPickClick)
      this._onStreetViewPickClick = null
    }
    if (this.map && this.onStationCanvasClick && !this._onItineraryMapDomClick) {
      container?.removeEventListener("click", this.onStationCanvasClick, true)
      container?.addEventListener("click", this.onStationCanvasClick, true)
    }
  }

  streetViewExternalUrl(lat, lng) {
    return `https://www.google.com/maps/@?api=1&map_action=pano&viewpoint=${encodeURIComponent(lat)},${encodeURIComponent(lng)}`
  }

  latLngForStreetView({ lat, lng, feature, routeId, ref } = {}) {
    if (Number.isFinite(lat) && Number.isFinite(lng)) return { lat: Number(lat), lng: Number(lng) }

    const coords = feature?.geometry?.coordinates
    if (Array.isArray(coords) && coords.length >= 2) {
      const [ lon, latitude ] = coords
      if (Number.isFinite(lon) && Number.isFinite(latitude)) return { lat: latitude, lng: lon }
    }

    const cached = routeId && ref ? this.stationCoordsByRouteRef[routeId]?.[ref] : null
    if (cached && Number.isFinite(cached.lat) && Number.isFinite(cached.lng)) {
      return { lat: cached.lat, lng: cached.lng }
    }

    return null
  }

  openStreetViewFromStation(options = {}) {
    const point = this.latLngForStreetView(options)
    if (!point) return
    this.openStreetView({ ...point, title: options.title || options.name || this.t("explore.street_view_title") })
  }

  async openStreetView({ lat, lng, title = null } = {}) {
    if (!Number.isFinite(lat) || !Number.isFinite(lng)) return
    this.ensureExploreUi()
    this.setStreetViewPickMode(false)
    if (this.element.classList.contains("map-split-layout--layers-open")) this.closeMobileLayers()

    const panel = this.streetViewPanelEl
    if (!panel) return

    const label = title || this.t("explore.street_view_title")
    const external = this.streetViewExternalUrl(lat, lng)
    const request = (this.streetViewRequest = (this.streetViewRequest || 0) + 1)

    // Clear any desktop drag offsets before the mobile bottom-sheet opens.
    ;[ "left", "top", "right", "bottom" ].forEach((side) => panel.style.removeProperty(side))
    delete panel.dataset.floated

    panel.hidden = false
    panel.innerHTML = `
      <div class="map-street-view-panel__sheet-handle" aria-hidden="true"></div>
      <div class="map-float-panel__head">
        <strong title="${this.escapeHtml(label)}">${this.escapeHtml(label)}</strong>
        <button type="button" class="map-float-panel__close" data-street-view-close aria-label="${this.escapeHtml(this.t("explore.street_view"))}">&times;</button>
      </div>
      <div class="map-street-view-panel__status" data-street-view-status>${this.escapeHtml(this.t("explore.street_view_loading"))}</div>
      <div class="map-street-view-panel__canvas" data-street-view-canvas hidden></div>
      <div class="map-float-panel__actions">
        <a class="map-float-panel__action" href="${this.escapeHtml(external)}" target="_blank" rel="noopener noreferrer">${this.escapeHtml(this.t("explore.street_view_open_external"))}</a>
      </div>
    `
    panel.querySelector("[data-street-view-close]")?.addEventListener("click", () => this.closeStreetView())
    void panel.offsetHeight
    panel.classList.add("is-open")
    this.placeStreetViewMarker(lat, lng)

    if (!this.googleMapsAvailable()) {
      this.setStreetViewStatus(panel, this.t("explore.street_view_open_external"))
      return
    }

    try {
      await this.loadGoogleMaps()
      if (request !== this.streetViewRequest) return
      if (window.__googleMapsAuthFailed) {
        this.setStreetViewStatus(panel, this.t("explore.street_view_billing"))
        return
      }

      const maps = window.google?.maps
      if (!maps?.StreetViewService || !maps?.StreetViewPanorama) throw new Error("Street View unavailable")

      const service = new maps.StreetViewService()
      const result = await new Promise((resolve) => {
        service.getPanorama({ location: { lat, lng }, radius: 120 }, (data, status) => {
          resolve({ data, status })
        })
      })
      if (request !== this.streetViewRequest) return

      if (result.status !== "OK" || !result.data?.location) {
        this.setStreetViewStatus(panel, this.t("explore.street_view_unavailable"))
        return
      }

      const canvas = panel.querySelector("[data-street-view-canvas]")
      const status = panel.querySelector(".map-street-view-panel__status")
      if (!canvas) return
      if (status) status.hidden = true
      canvas.hidden = false
      // Force layout before Google measures the container (was display:none).
      void canvas.offsetHeight

      const panoLocation = result.data.location.latLng
      const panoLat = typeof panoLocation.lat === "function" ? panoLocation.lat() : panoLocation.lat
      const panoLng = typeof panoLocation.lng === "function" ? panoLocation.lng() : panoLocation.lng
      const heading = this.bearingDegrees(panoLat, panoLng, lat, lng)

      if (this.streetViewPanorama) {
        this.unbindStreetViewPanoramaListeners()
        this.streetViewPanorama.setVisible(false)
        this.streetViewPanorama = null
      }
      this.streetViewPanorama = new maps.StreetViewPanorama(canvas, {
        pano: result.data.location.pano,
        position: panoLocation,
        pov: { heading, pitch: 0 },
        zoom: 0,
        addressControl: true,
        fullscreenControl: true,
        motionTracking: false,
        motionTrackingControl: false
      })
      this.streetViewPanorama.setVisible(true)
      this.placeStreetViewMarker(panoLat, panoLng, heading)
      this.bindStreetViewPanoramaListeners()
      // Blank/gray canvas is common until Google gets a resize after unhide / sheet slide-up.
      const resizePano = () => {
        try {
          maps.event?.trigger?.(this.streetViewPanorama, "resize")
        } catch (_error) { /* ignore */ }
      }
      requestAnimationFrame(resizePano)
      setTimeout(resizePano, 360)
    } catch (_error) {
      if (request !== this.streetViewRequest) return
      const message = window.__googleMapsAuthFailed
        ? this.t("explore.street_view_billing")
        : this.t("explore.street_view_error")
      this.setStreetViewStatus(panel, message)
    }
  }

  bindStreetViewPanoramaListeners() {
    const pano = this.streetViewPanorama
    const maps = window.google?.maps
    if (!pano || !maps?.event) return

    this.unbindStreetViewPanoramaListeners()
    this._streetViewPanoListeners = [
      maps.event.addListener(pano, "position_changed", () => this.syncStreetViewMarkerFromPanorama()),
      maps.event.addListener(pano, "pov_changed", () => this.syncStreetViewMarkerFromPanorama())
    ]
  }

  unbindStreetViewPanoramaListeners() {
    const maps = window.google?.maps
    if (maps?.event && Array.isArray(this._streetViewPanoListeners)) {
      this._streetViewPanoListeners.forEach((listener) => {
        try { maps.event.removeListener(listener) } catch (_error) { /* ignore */ }
      })
    }
    this._streetViewPanoListeners = null
  }

  syncStreetViewMarkerFromPanorama() {
    const pano = this.streetViewPanorama
    if (!pano) return
    const position = pano.getPosition?.()
    const pov = pano.getPov?.()
    if (!position) return
    const lat = typeof position.lat === "function" ? position.lat() : position.lat
    const lng = typeof position.lng === "function" ? position.lng() : position.lng
    const heading = Number.isFinite(pov?.heading) ? pov.heading : this.streetViewHeading
    this.placeStreetViewMarker(lat, lng, heading)
  }

  bearingDegrees(fromLat, fromLng, toLat, toLng) {
    if (![ fromLat, fromLng, toLat, toLng ].every(Number.isFinite)) return 0
    const toRad = Math.PI / 180
    const φ1 = fromLat * toRad
    const φ2 = toLat * toRad
    const Δλ = (toLng - fromLng) * toRad
    const y = Math.sin(Δλ) * Math.cos(φ2)
    const x = Math.cos(φ1) * Math.sin(φ2) - Math.sin(φ1) * Math.cos(φ2) * Math.cos(Δλ)
    return (Math.atan2(y, x) * 180 / Math.PI + 360) % 360
  }

  setStreetViewStatus(panel, message) {
    const status = panel?.querySelector?.("[data-street-view-status], .map-street-view-panel__status")
    const canvas = panel?.querySelector?.("[data-street-view-canvas]")
    if (canvas) canvas.hidden = true
    if (status) {
      status.hidden = false
      status.textContent = message
    }
  }

  placeStreetViewMarker(lat, lng, heading = null) {
    if (!this.map || !window.L || !Number.isFinite(lat) || !Number.isFinite(lng)) return
    if (Number.isFinite(heading)) this.streetViewHeading = heading
    const deg = Number.isFinite(this.streetViewHeading) ? this.streetViewHeading : 0
    const html = `<div class="map-street-view-peg" style="--heading: ${deg}deg" title="${this.escapeHtml(this.t("explore.street_view"))}"><div class="map-street-view-peg__cone"></div><div class="map-street-view-peg__dot"></div></div>`
    const icon = window.L.divIcon({
      className: "map-street-view-peg-icon",
      html,
      iconSize: [ 40, 40 ],
      iconAnchor: [ 20, 20 ]
    })
    if (this.streetViewMarker) {
      this.streetViewMarker.setLatLng([ lat, lng ])
      this.streetViewMarker.setIcon(icon)
      return
    }
    this.streetViewMarker = window.L.marker([ lat, lng ], {
      icon,
      pane: "vehicles",
      interactive: false,
      keyboard: false
    }).addTo(this.map)
  }

  closeStreetView({ silent = false } = {}) {
    this.streetViewRequest = (this.streetViewRequest || 0) + 1
    this.unbindStreetViewPanoramaListeners()
    if (this.streetViewPanorama) {
      try { this.streetViewPanorama.setVisible(false) } catch (_error) { /* ignore */ }
      this.streetViewPanorama = null
    }
    if (this.streetViewMarker) {
      this.streetViewMarker.remove()
      this.streetViewMarker = null
    }
    this.streetViewHeading = null
    if (this.streetViewPanelEl) {
      const panel = this.streetViewPanelEl
      panel.classList.remove("is-open")
      const finishClose = () => {
        if (panel.classList.contains("is-open")) return
        panel.hidden = true
        if (!silent) panel.innerHTML = ""
      }
      if (silent || !window.matchMedia("(max-width: 767px)").matches) {
        finishClose()
      } else {
        const onEnd = (event) => {
          if (event.target !== panel || event.propertyName !== "transform") return
          panel.removeEventListener("transitionend", onEnd)
          finishClose()
        }
        panel.addEventListener("transitionend", onEnd)
        setTimeout(finishClose, 400)
      }
    }
  }

  async copyShareUrl(url = this.shareUrl()) {
    const input = document.querySelector("[data-controller='ruby-ui--dialog'] [data-share-url]")
    const status = document.querySelector("[data-controller='ruby-ui--dialog'] [data-share-status]")
    try {
      await navigator.clipboard?.writeText(url)
    } catch (_error) {
      input?.focus()
      input?.select()
    }
    if (status) status.textContent = this.t("explore.share_copied")
  }

  async loadAlerts() {
    this.alertsLoadedAt = Date.now()
    try {
      const response = await fetch("/api/alerts")
      if (!response.ok) return
      const data = await response.json()
      this.renderAlertBanner(Array.isArray(data.alerts) ? data.alerts : [])
    } catch (_error) {
      // optional feed
    }
  }

  renderAlertBanner(alerts) {
    this.ensureExploreUi()
    const el = this.alertBannerEl
    if (!el) return
    const visible = alerts.filter((alert) => alert?.id && !this.dismissedAlertIds.has(String(alert.id)))
    if (visible.length === 0) {
      el.hidden = true
      el.replaceChildren()
      return
    }

    el.hidden = false
    el.innerHTML = visible.map((alert) => `
      <div class="map-alert-banner__item" data-alert-id="${this.escapeHtml(alert.id)}">
        <span class="map-alert-banner__text">
          ${alert.operator ? `<strong>${this.escapeHtml(alert.operator)}</strong>` : ""}
          <span>${this.escapeHtml(alert.title || alert.message || "")}</span>
          ${alert.message && alert.title ? `<small>${this.escapeHtml(alert.message)}</small>` : ""}
        </span>
        ${this.safeAlertUrl(alert.url) ? `<a href="${this.escapeHtml(this.safeAlertUrl(alert.url))}" target="_blank" rel="noopener">${this.escapeHtml(this.t("explore.alert_details"))}</a>` : ""}
        <button type="button" data-alert-dismiss="${this.escapeHtml(alert.id)}">&times;</button>
      </div>
    `).join("")
    el.querySelectorAll("[data-alert-dismiss]").forEach((button) => {
      button.addEventListener("click", () => {
        this.dismissedAlertIds.add(String(button.dataset.alertDismiss))
        this.renderAlertBanner(alerts)
      })
    })
  }

  safeAlertUrl(url) {
    try {
      const parsed = new URL(String(url || ""))
      return parsed.protocol === "https:" || parsed.protocol === "http:" ? parsed.href : null
    } catch (_error) {
      return null
    }
  }

  rideStamps() {
    try {
      const raw = window.localStorage?.getItem(RIDE_STAMP_STORAGE_KEY)
      const parsed = raw ? JSON.parse(raw) : []
      return Array.isArray(parsed) ? parsed : []
    } catch (_error) {
      return []
    }
  }

  recordRideStamp(ride) {
    if (!ride) return null
    const stamps = this.rideStamps()
    const entry = {
      date: this.simulationDateString(),
      route_id: ride.route_id,
      trip_id: ride.key || null,
      train_number: ride.train_number || ride.label || null,
      destination_name: ride.destination_name || null,
      km: Number.isFinite(ride.km) ? Math.round(ride.km * 10) / 10 : null
    }
    const stampKey = (stamp) => `${stamp.date}:${stamp.route_id}:${stamp.trip_id || stamp.train_number}`
    const key = stampKey(entry)
    if (stamps.some((stamp) => stampKey(stamp) === key)) return null
    stamps.unshift(entry)
    try {
      window.localStorage?.setItem(RIDE_STAMP_STORAGE_KEY, JSON.stringify(stamps.slice(0, 80)))
    } catch (_error) {
      // ignore
    }
    return entry
  }

  // Freeway congestion (國道): toggled from the left panel, remembered per browser.
  initTrafficLayer() {
    this.traffic = new TrafficLayer(this.map, {
      shapesUrl: this.trafficShapesUrlValue,
      liveUrl: this.trafficLiveUrlValue,
      roadsUrl: this.trafficRoadsUrlValue,
      labels: this.trafficLabelsValue
    })
    const button = this.element.querySelector("[data-tool='traffic']")
    if (button) this.traffic.bindButton(button)
    if (TrafficLayer.savedEnabled()) this.traffic.setEnabled(true, { remember: false })
  }

  toggleTraffic(event) {
    event?.preventDefault?.()
    this.traffic?.toggle()
  }

  syncExploreToolState() {
    if (!this.exploreToolsEl) return
    const streetViewButton = this.element.querySelector("[data-tool='street-view']")
    streetViewButton?.classList.toggle("is-active", this.streetViewPickMode)
    streetViewButton?.setAttribute("aria-pressed", this.streetViewPickMode ? "true" : "false")
    const note = this.exploreToolsEl.querySelector(".map-explore-tools__note")
    if (note && this.streetViewPickMode) {
      note.hidden = false
      note.textContent = this.t("explore.street_view_pick")
    }
  }

  clearStreetViewPickNote() {
    const note = this.exploreToolsEl?.querySelector?.(".map-explore-tools__note")
    if (!note) return
    if (note.textContent === this.t("explore.street_view_pick")) {
      note.hidden = true
      note.textContent = ""
    }
  }

  ensureExploreUi() {
    if (this.exploreToolsEl) return
    const host = this.hasMapTarget
      ? (this.mapTarget.parentElement || this.mapTarget)
      : this.element

    const banner = document.createElement("div")
    banner.className = "map-alert-banner"
    banner.hidden = true
    host.appendChild(banner)
    this.alertBannerEl = banner

    const tools = document.createElement("div")
    tools.className = "map-explore-tools"
    // Share / street view / report live in the left panel; the map only
    // keeps the street-view pick hint.
    tools.innerHTML = `<span class="map-explore-tools__note" hidden></span>`
    host.appendChild(tools)
    this.exploreToolsEl = tools

    const stationBoard = document.createElement("div")
    stationBoard.className = "map-float-panel map-station-board-panel"
    stationBoard.hidden = true
    host.appendChild(stationBoard)
    this.stationBoardEl = stationBoard
    this.enableFloatingDrag(stationBoard, ".map-float-panel__head")

    const streetView = document.createElement("div")
    streetView.className = "map-float-panel map-street-view-panel"
    streetView.hidden = true
    host.appendChild(streetView)
    this.streetViewPanelEl = streetView
    this.enableFloatingDrag(streetView, ".map-float-panel__head")
  }

  itineraryLabels() {
    if (!this.hasItineraryPlannerTarget) return {}
    if (!this._itineraryLabels) {
      try {
        this._itineraryLabels = JSON.parse(this.itineraryPlannerTarget.dataset.labels || "{}")
      } catch (_error) {
        this._itineraryLabels = {}
      }
    }
    return this._itineraryLabels
  }

  itineraryLabel(key, vars = {}) {
    const labels = this.itineraryLabels()
    const raw = key.split(".").reduce((node, part) => node && node[part], labels)
    if (typeof raw !== "string") return ""
    return raw.replace(/%\{(\w+)\}/g, (_match, name) => vars[name] ?? "")
  }

  // Dropdown opens as soon as the user types (2+ chars) and shows a status row
  // right away; the request itself is only lightly debounced.
  suggestItineraryPlace(event) {
    const input = event.currentTarget
    if (event.type === "input") this.clearItinerarySelection(input)
    // Re-focusing a field that already holds a chosen place must not reopen the list.
    if (event.type === "focus" && this.itineraryPlaceSelected(input)) return

    const list = this.itineraryListFor(input)
    const query = input.value.trim()
    if (!list || [ ...query ].length < 2) {
      this.cancelItinerarySuggest(input)
      this.hideItineraryList(list)
      return
    }

    this.renderItineraryStatus(list, this.itineraryLabel("searching"))
    this.itinerarySuggestTimers ||= new Map()
    clearTimeout(this.itinerarySuggestTimers.get(input))
    this.itinerarySuggestTimers.set(input, setTimeout(() => this.fetchItineraryPlaces(input, list, query), 80))
  }

  cancelItinerarySuggest(input) {
    clearTimeout(this.itinerarySuggestTimers?.get(input))
    this.itinerarySuggestAborts?.get(input)?.abort()
  }

  clearItinerarySelection(input) {
    delete input.dataset.lat
    delete input.dataset.lon
    delete input.dataset.kind
    delete input.dataset.placeId
    delete input.dataset.placeTypes
    this.syncItineraryReady()
  }

  itineraryPlaceSelected(input) {
    return Boolean(input?.dataset?.lat && input?.dataset?.lon)
  }

  // Planning needs a place picked from the list (or a map point / current
  // location); free text that matches nothing is never submitted.
  itineraryReady() {
    const origin = this.itineraryOriginInput()
    const destination = this.itineraryDestinationInput()
    return Boolean(origin && destination) &&
      this.itineraryPlaceSelected(origin) &&
      this.itineraryPlaceSelected(destination) &&
      this.itineraryViaInputs().every((input) => !input.value.trim() || this.itineraryPlaceSelected(input))
  }

  syncItineraryReady() {
    const ready = this.itineraryReady()
    if (this.hasItineraryPlanButtonTarget) {
      this.itineraryPlanButtonTarget.disabled = !ready
      this.itineraryPlanButtonTarget.setAttribute("aria-disabled", String(!ready))
    }

    let pending = false
    this.itineraryStopInputs().forEach((input) => {
      const unselected = input.value.trim().length > 0 && !this.itineraryPlaceSelected(input)
      input.classList.toggle("itinerary-planner__input--unselected", unselected)
      input.setAttribute("aria-invalid", String(unselected))
      pending ||= unselected
    })

    if (!this.hasItineraryStatusTarget) return
    const hint = this.itineraryLabel("pick_from_list")
    if (pending && !this.itineraryPayload?.length) {
      this.itineraryStatusTarget.textContent = hint
    } else if (this.itineraryStatusTarget.textContent === hint) {
      this.itineraryStatusTarget.textContent = ""
    }
  }

  itineraryPlanButtonTargetConnected() {
    this.syncItineraryReady()
  }

  // Block submit (Enter key, buttons) until both ends are picked from the list.
  guardItineraryReady() {
    if (this.itineraryReady()) return true

    const missing = this.itineraryStopInputs()
      .filter((input) => input.value.trim() || input === this.itineraryOriginInput() || input === this.itineraryDestinationInput())
      .find((input) => !this.itineraryPlaceSelected(input))
    if (this.hasItineraryStatusTarget) {
      this.itineraryStatusTarget.textContent = this.itineraryLabel("pick_from_list")
    }
    missing?.classList.add("itinerary-planner__input--unselected")
    missing?.focus()
    return false
  }

  itineraryListFor(input) {
    return input?.closest?.('[data-role="stop"]')?.querySelector('[data-role="stop-suggest"]') || null
  }

  itineraryMaxVias() {
    const value = Number(this.itineraryLabels().max_vias)
    return Number.isFinite(value) && value > 0 ? value : 8
  }

  itineraryStopRows() {
    return this.hasItineraryStopsTarget ? [ ...this.itineraryStopsTarget.querySelectorAll('[data-role="stop"]') ] : []
  }

  itineraryStopInputs() {
    return this.itineraryStopRows().map((row) => row.querySelector('[data-role="stop-place"]')).filter(Boolean)
  }

  itineraryOriginInput() {
    return this.hasItineraryStopsTarget
      ? this.itineraryStopsTarget.querySelector('[data-kind="origin"] [data-role="stop-place"]')
      : null
  }

  itineraryDestinationInput() {
    return this.hasItineraryStopsTarget
      ? this.itineraryStopsTarget.querySelector('[data-kind="destination"] [data-role="stop-place"]')
      : null
  }

  // Stops between origin and destination (three or more places).
  itineraryViaRows() {
    return this.itineraryStopRows().filter((row) => row.dataset.kind === "via")
  }

  itineraryViaInputs() {
    return this.itineraryViaRows().map((row) => row.querySelector('[data-role="stop-place"]')).filter(Boolean)
  }

  itineraryViaPayload() {
    return this.itineraryViaRows().map((row) => {
      const input = row.querySelector('[data-role="stop-place"]')
      if (!input || !input.value.trim()) return null
      const stay = Number(row.querySelector('[data-role="stop-stay"]')?.value)
      return {
        ...this.itineraryPlace(input),
        stay_minutes: Number.isFinite(stay) ? Math.max(0, Math.round(stay)) : 30
      }
    }).filter(Boolean)
  }

  addItineraryVia(event) {
    event?.preventDefault?.()
    if (!this.hasItineraryStopsTarget || !this.hasItineraryViaTemplateTarget) return
    if (this.itineraryViaRows().length >= this.itineraryMaxVias()) {
      if (this.hasItineraryStatusTarget) this.itineraryStatusTarget.textContent = this.itineraryLabel("via_limit")
      return
    }
    const row = this.itineraryViaTemplateTarget.content.firstElementChild.cloneNode(true)
    const destination = this.itineraryStopsTarget.querySelector('[data-kind="destination"]')
    this.itineraryStopsTarget.insertBefore(row, destination)
    this.syncItineraryStopRoles()
    this.syncItineraryReady()
    row.querySelector('[data-role="stop-place"]')?.focus()
  }

  removeItineraryVia(event) {
    event?.preventDefault?.()
    const row = event.currentTarget.closest('[data-role="stop"]')
    if (!row || row.dataset.kind !== "via") return
    const input = row.querySelector('[data-role="stop-place"]')
    if (input) this.cancelItinerarySuggest(input)
    row.remove()
    this.syncItineraryStopRoles()
    this.syncItineraryReady()
  }

  syncItineraryStopRoles() {
    const rows = this.itineraryStopRows()
    const labels = this.itineraryLabels()
    let viaIndex = 0
    rows.forEach((row, index) => {
      const kind = index === 0 ? "origin" : index === rows.length - 1 ? "destination" : "via"
      row.dataset.kind = kind
      const label = row.querySelector('[data-role="stop-label"]')
      const input = row.querySelector('[data-role="stop-place"]')
      const stay = row.querySelector('[data-role="stop-stay-wrap"]')
      const remove = row.querySelector('[data-role="stop-remove"]')
      if (kind === "origin") {
        if (label) label.textContent = labels.origin || ""
        if (input) input.placeholder = labels.origin_placeholder || input.placeholder
      } else if (kind === "destination") {
        if (label) label.textContent = labels.destination || ""
        if (input) input.placeholder = labels.destination_placeholder || input.placeholder
      } else {
        viaIndex += 1
        if (label) label.textContent = (label.dataset.format || labels.via_label || "%{n}").replace("%{n}", String(viaIndex))
        if (input) input.placeholder = labels.via_placeholder || input.placeholder
      }
      if (stay) stay.hidden = kind !== "via"
      if (remove) remove.hidden = kind !== "via"
    })
  }

  // Pointer drag from the handle (HTML5 DnD is unreliable when only the
  // handle should start a move — dragstart's target is the row, not the grip).
  startItineraryStopDrag(event) {
    if (event.pointerType === "mouse" && event.button !== 0) return
    const row = event.currentTarget.closest('[data-role="stop"]')
    if (!row || !this.hasItineraryStopsTarget) return
    event.preventDefault()
    this.stopItineraryStopDrag()
    this._itineraryDragStop = row
    row.classList.add("is-dragging")
    this._onItineraryStopDragMove = (moveEvent) => this.moveItineraryStopDrag(moveEvent)
    this._onItineraryStopDragEnd = () => this.stopItineraryStopDrag({ commit: true })
    window.addEventListener("pointermove", this._onItineraryStopDragMove)
    window.addEventListener("pointerup", this._onItineraryStopDragEnd)
    window.addEventListener("pointercancel", this._onItineraryStopDragEnd)
  }

  moveItineraryStopDrag(event) {
    const row = this._itineraryDragStop
    if (!row || !this.hasItineraryStopsTarget) return
    const stack = document.elementsFromPoint(event.clientX, event.clientY)
    const over = stack.find((node) => node.matches?.('[data-role="stop"]') && node !== row)
    if (!over) return
    const bounds = over.getBoundingClientRect()
    const before = event.clientY < bounds.top + bounds.height / 2
    this.itineraryStopsTarget.insertBefore(row, before ? over : over.nextSibling)
  }

  stopItineraryStopDrag({ commit = false } = {}) {
    if (this._onItineraryStopDragMove) {
      window.removeEventListener("pointermove", this._onItineraryStopDragMove)
      this._onItineraryStopDragMove = null
    }
    if (this._onItineraryStopDragEnd) {
      window.removeEventListener("pointerup", this._onItineraryStopDragEnd)
      window.removeEventListener("pointercancel", this._onItineraryStopDragEnd)
      this._onItineraryStopDragEnd = null
    }
    this._itineraryDragStop?.classList.remove("is-dragging")
    this._itineraryDragStop = null
    if (commit) {
      this.syncItineraryStopRoles()
      this.syncItineraryReady()
    }
  }

  pickItineraryStop(event) {
    if (!this.map) return
    if (this.streetViewPickMode) this.setStreetViewPickMode(false)
    const row = event.currentTarget.closest('[data-role="stop"]')
    const input = row?.querySelector('[data-role="stop-place"]')
    if (!input) return
    const kind = row.dataset.kind || "via"
    this.itineraryPickField = kind === "via" ? "via" : kind
    this._itineraryPickViaInput = kind === "via" ? input : null
    this._itineraryPickInput = input
    if (this.hasItineraryStatusTarget) this.itineraryStatusTarget.textContent = this.itineraryLabels().picking || ""
    this.beginItineraryMapPick()
  }

  hideItineraryList(list) {
    if (!list) return
    list.replaceChildren()
    list.classList.add("hidden")
  }

  // Two requests in parallel: the fast local lookup (stations, bus poles) opens
  // the dropdown right away; the slower landmark lookup (Google / OSM) lands
  // at the top when it answers.
  async fetchItineraryPlaces(input, list, query) {
    this.itinerarySuggestAborts ||= new Map()
    this.itinerarySuggestAborts.get(input)?.abort()
    const controller = new AbortController()
    this.itinerarySuggestAborts.set(input, controller)
    const state = { local: [], landmarks: [], localDone: false, landmarksDone: false }
    const stale = () => controller.signal.aborted || input.value.trim() !== query || this.itineraryPlaceSelected(input)
    // Same query again (backspacing, re-focusing): answer from this page's memory.
    this.itineraryPlaceCache ||= new Map()
    const load = async (scope, key) => {
      const cacheKey = `${scope}:${query}`
      const cached = this.itineraryPlaceCache.get(cacheKey)
      if (cached) {
        state[key] = cached
        state[`${key}Done`] = true
        this.renderItineraryProgress(input, list, state)
        return
      }
      try {
        const response = await fetch(
          `/api/itineraries/places?q=${encodeURIComponent(query)}&scope=${scope}`,
          { signal: controller.signal }
        )
        if (stale()) return
        const body = response.ok ? await response.json() : {}
        if (stale()) return
        state[key] = Array.isArray(body.places) ? body.places : []
        if (response.ok && state[key].length) {
          if (this.itineraryPlaceCache.size > 80) this.itineraryPlaceCache.delete(this.itineraryPlaceCache.keys().next().value)
          this.itineraryPlaceCache.set(cacheKey, state[key])
        }
      } catch (error) {
        if (error.name === "AbortError") return
        state[key] = []
      }
      state[`${key}Done`] = true
      this.renderItineraryProgress(input, list, state)
    }
    await Promise.all([ load("local", "local"), load("landmarks", "landmarks") ])
  }

  renderItineraryProgress(input, list, state) {
    if (this.itineraryPlaceSelected(input)) return
    const places = [ ...state.landmarks, ...state.local ]
    if (!places.length) {
      if (state.localDone && state.landmarksDone) this.renderItineraryStatus(list, this.itineraryLabel("no_places"))
      return
    }
    this.renderItinerarySuggestions(input, list, places)
    if (!state.landmarksDone) {
      const item = document.createElement("li")
      item.className = "itinerary-suggest__status"
      item.textContent = this.itineraryLabel("searching_landmarks")
      list.appendChild(item)
    }
  }

  renderItineraryStatus(list, text) {
    const item = document.createElement("li")
    item.className = "itinerary-suggest__status"
    item.textContent = text
    list.replaceChildren(item)
    list.classList.remove("hidden")
  }

  renderItinerarySuggestions(input, list, places) {
    list.replaceChildren()
    if (!places.length) {
      this.renderItineraryStatus(list, this.itineraryLabel("no_places"))
      return
    }
    places.forEach((place) => {
      const item = document.createElement("li")
      const button = document.createElement("button")
      button.type = "button"
      button.className = "itinerary-suggest__item"
      const label = place.label || place.name || ""
      const name = document.createElement("span")
      name.className = "itinerary-suggest__name"
      name.textContent = label
      button.appendChild(name)
      if (place.detail) {
        const detail = document.createElement("span")
        detail.className = "itinerary-suggest__detail"
        detail.textContent = place.detail
        button.appendChild(detail)
      }
      button.addEventListener("click", () => {
        this.cancelItinerarySuggest(input)
        input.value = label
        input.dataset.lat = place.lat
        input.dataset.lon = place.lon
        if (place.kind) input.dataset.kind = place.kind
        else delete input.dataset.kind
        if (place.place_id) input.dataset.placeId = place.place_id
        else delete input.dataset.placeId
        if (Array.isArray(place.types) && place.types.length) input.dataset.placeTypes = place.types.join(",")
        else delete input.dataset.placeTypes
        this.hideItineraryList(list)
        this.syncItineraryReady()
      })
      button.addEventListener("keydown", (event) => this.navigateItinerarySuggest(event, input, list))
      item.appendChild(button)
      list.appendChild(item)
    })
    list.classList.remove("hidden")
  }

  focusItinerarySuggest(event) {
    const list = this.itineraryListFor(event.currentTarget)
    const first = list?.querySelector(".itinerary-suggest__item")
    if (!first) return
    event.preventDefault()
    first.focus()
  }

  navigateItinerarySuggest(event, input, list) {
    if (event.key === "Escape") {
      this.hideItineraryList(list)
      input.focus()
      return
    }
    if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return
    const items = [ ...list.querySelectorAll(".itinerary-suggest__item") ]
    const index = items.indexOf(document.activeElement)
    event.preventDefault()
    if (event.key === "ArrowUp" && index <= 0) {
      input.focus()
      return
    }
    items[index + (event.key === "ArrowDown" ? 1 : -1)]?.focus()
  }

  itineraryPlace(input) {
    if (input.dataset.lat && input.dataset.lon) {
      const place = { lat: Number(input.dataset.lat), lon: Number(input.dataset.lon), name: input.value }
      if (input.dataset.placeId) place.place_id = input.dataset.placeId
      if (input.dataset.placeTypes) place.types = input.dataset.placeTypes.split(",").filter(Boolean)
      return place
    }
    return { query: input.value.trim() }
  }

  openPlanSidebarIfNeeded() {
    if (this.pageModeFromPath() !== "plan") return
    this.warmItineraryGraph()
    if (!window.matchMedia("(max-width: 767px)").matches) return
    this.openMobileLayers()
  }

  warmItineraryGraph() {
    if (this._itineraryGraphWarm) return
    this._itineraryGraphWarm = true
    // Touch the places endpoint so Graph.current is loaded before the user plans.
    fetch("/api/itineraries/places?q=%E5%8F%B0%E5%8C%97&scope=local", { headers: { Accept: "application/json" } }).catch(() => {})
  }

  async planItinerary(event) {
    event?.preventDefault?.()
    if (!this.itineraryOriginInput() || !this.hasItineraryStatusTarget) return
    if (!this.guardItineraryReady()) return
    const labels = this.itineraryLabels()
    this.itineraryStopInputs().forEach((input) => this.hideItineraryList(this.itineraryListFor(input)))
    const via = this.itineraryViaPayload()
    this.itineraryStatusTarget.textContent = (via.length ? labels.trip_working : labels.working) || ""
    this.itineraryResultsTarget?.replaceChildren()
    this.itineraryTrip = null
    this.itineraryTripLeg = 0
    this.renderItineraryTrip()
    const token = document.querySelector("meta[name='csrf-token']")?.content
    const payload = {
      origin: this.itineraryPlace(this.itineraryOriginInput()),
      destination: this.itineraryPlace(this.itineraryDestinationInput()),
      depart_at: this.hasItineraryDepartTarget ? this.itineraryDepartTarget.value : "",
      modes: this.selectedItineraryModes(),
      allow_taxi: this.itineraryAllowTaxiEnabled(),
      ...(via.length ? { via } : {})
    }
    const request = (extra = {}) => fetch("/api/itineraries", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Accept: "application/json",
        "X-CSRF-Token": token || ""
      },
      body: JSON.stringify({ ...payload, ...extra })
    })
    const runId = (this.itineraryPlanRun = (this.itineraryPlanRun || 0) + 1)
    try {
      // A quick first answer (best connections, no alternatives or street
      // geometry) shows while the full search is still running.
      if (!via.length) {
        try {
          const quick = await request({ fast: true })
          const quickBody = quick.ok ? await quick.json() : null
          if (runId !== this.itineraryPlanRun) return
          if (quickBody?.itineraries?.length) {
            this.itineraryPayloadModes = this.selectedItineraryModes().join(",")
            this.applyItineraryLeg(quickBody.itineraries, quickBody.corridor)
            this.itineraryStatusTarget.textContent = labels.refining || labels.working || ""
            this.renderItineraryResults()
            this.drawItinerary(this.itinerarySelectedIndex, { fit: true })
          }
        } catch (_error) {
          // The full search below still answers.
        }
      }
      const response = await request()
      if (runId !== this.itineraryPlanRun) return
      const body = await response.json()
      if (!response.ok) {
        this.itineraryStatusTarget.textContent = labels.failed || ""
        this.clearItinerary()
        return
      }
      this.itineraryPayloadModes = this.selectedItineraryModes().join(",")
      this.itineraryTrip = body.trip || null
      this.itineraryTripLeg = 0
      this.applyItineraryLeg(body.itineraries, body.corridor)
      this.renderItineraryTrip()
      if (!this.itineraryPayload.length) {
        this.itineraryStatusTarget.textContent = this.itineraryTrip
          ? this.itineraryLabel("trip_failed", { n: (this.itineraryTrip.failed_leg ?? 0) + 1 })
          : (body.notice || labels.empty || "")
        this.clearItinerary()
        return
      }
      this.itineraryStatusTarget.textContent = this.itineraryTrip?.failed_leg != null
        ? this.itineraryLabel("trip_failed", { n: this.itineraryTrip.failed_leg + 1 })
        : (body.notice || "")
      this.renderItineraryResults()
      this.drawItinerary(this.itinerarySelectedIndex, { fit: true })
      if (this.itineraryTrip) this.fitItineraryTrip()
    } catch (_error) {
      this.itineraryStatusTarget.textContent = labels.failed || ""
    }
  }

  applyItineraryLeg(itineraries, corridor) {
    this.itineraryPayload = itineraries || []
    this.itineraryCorridor = corridor || { stages: [], segments: [] }
    this.itinerarySelectedIndex = Number.isInteger(this.itineraryCorridor.default_option)
      ? this.itineraryCorridor.default_option
      : 0
    this.itineraryStagePicks = this.defaultItineraryStagePicks(this.itinerarySelectedIndex)
  }

  itineraryStopLetter(index) {
    return String.fromCharCode(65 + index)
  }

  formatItineraryMinutes(total) {
    const minutes = Math.max(0, Math.round(Number(total) || 0))
    if (minutes < 60) return this.itineraryLabel("minutes", { count: minutes })
    return this.itineraryLabel("hours_minutes", { hours: Math.floor(minutes / 60), minutes: minutes % 60 })
  }

  // Three or more places: one tab per leg (A→B, B→C …) plus the stay times.
  renderItineraryTrip() {
    if (!this.hasItineraryTripTarget) return
    const list = this.itineraryTripTarget
    list.replaceChildren()
    const trip = this.itineraryTrip
    if (!trip?.legs?.length) {
      list.classList.add("hidden")
      return
    }
    list.classList.remove("hidden")

    if (trip.total_minutes != null) {
      const summary = document.createElement("li")
      summary.className = "itinerary-trip__summary"
      const duration = this.formatItineraryMinutes(trip.total_minutes)
      summary.textContent = trip.stay_minutes > 0
        ? this.itineraryLabel("trip_total", { duration, stay: this.formatItineraryMinutes(trip.stay_minutes) })
        : this.itineraryLabel("trip_total_no_stay", { duration })
      list.appendChild(summary)
    }

    trip.legs.forEach((leg, index) => {
      const item = document.createElement("li")
      const button = document.createElement("button")
      button.type = "button"
      button.className = "itinerary-trip__leg"
      const active = index === this.itineraryTripLeg
      button.classList.toggle("itinerary-trip__leg--active", active)
      button.classList.toggle("itinerary-trip__leg--failed", !leg.itineraries?.length)
      button.setAttribute("aria-pressed", String(active))

      const badge = document.createElement("span")
      badge.className = "itinerary-trip__badge"
      badge.textContent = `${this.itineraryStopLetter(index)}→${this.itineraryStopLetter(index + 1)}`
      const names = document.createElement("span")
      names.className = "itinerary-trip__names"
      names.textContent = `${leg.from?.name || ""} → ${leg.to?.name || ""}`
      const time = document.createElement("span")
      time.className = "itinerary-trip__time"
      time.textContent = leg.arrive_at
        ? `${this.itineraryClock(leg.depart_at)} – ${this.itineraryClock(leg.arrive_at)}`
        : this.itineraryLabel("trip_leg", { n: index + 1 })
      button.append(badge, names, time)
      button.addEventListener("click", () => this.selectItineraryTripLeg(index))
      item.appendChild(button)

      if (leg.stay_minutes > 0) {
        const stay = document.createElement("p")
        stay.className = "itinerary-trip__stay"
        stay.textContent = this.itineraryLabel("trip_stay", {
          place: leg.to?.name || "",
          stay: this.formatItineraryMinutes(leg.stay_minutes),
          until: this.itineraryClock(trip.legs[index + 1]?.depart_at)
        })
        item.appendChild(stay)
      }
      list.appendChild(item)
    })
  }

  selectItineraryTripLeg(index) {
    const leg = this.itineraryTrip?.legs?.[index]
    if (!leg) return
    this.itineraryTripLeg = index
    this.applyItineraryLeg(leg.itineraries, leg.corridor)
    this.renderItineraryTrip()
    if (!this.itineraryPayload.length) {
      this.itineraryResultsTarget?.replaceChildren()
      this.itineraryStatusTarget.textContent = this.itineraryLabel("trip_failed", { n: index + 1 })
      this.clearItinerary()
      return
    }
    this.itineraryStatusTarget.textContent = leg.notice || ""
    this.renderItineraryResults()
    this.drawItinerary(this.itinerarySelectedIndex, { fit: true })
  }

  itineraryTripStops() {
    const legs = this.itineraryTrip?.legs || []
    if (!legs.length) return []
    return [ legs[0].from, ...legs.map((leg) => leg.to) ].filter(Boolean)
  }

  fitItineraryTrip() {
    if (!this.map || !window.L) return
    const points = this.itineraryTripStops()
      .map((stop) => [ Number(stop.lat), Number(stop.lon) ])
      .filter(([ lat, lon ]) => Number.isFinite(lat) && Number.isFinite(lon))
    if (points.length > 1) this.map.fitBounds(points, { padding: [ 48, 48 ], maxZoom: 15 })
  }

  // Stops outside the leg being shown still get their letter on the map.
  drawItineraryTripStops() {
    if (!this.itineraryTrip || !this.itineraryLayer || !window.L) return
    const leg = this.itineraryTripLeg || 0
    this.itineraryTripStops().forEach((stop, index) => {
      if (index === leg || index === leg + 1) return
      const lat = Number(stop.lat)
      const lon = Number(stop.lon)
      if (!Number.isFinite(lat) || !Number.isFinite(lon)) return
      this.itineraryLayer.addLayer(this.itineraryEndpointMarker([ lat, lon ], {
        kind: "via",
        name: stop.name || "",
        label: this.itineraryStopLetter(index)
      }))
    })
  }

  // Preferred transport modes (checkboxes in the planner). All checked = no filter.
  itineraryModeTargetConnected(input) {
    const saved = this.savedItineraryModes()
    if (saved) input.checked = saved.includes(input.value)
  }

  itineraryAllowTaxiTargetConnected(input) {
    input.checked = this.savedItineraryAllowTaxi()
  }

  selectedItineraryModes() {
    return this.hasItineraryModeTarget
      ? this.itineraryModeTargets.filter((input) => input.checked).map((input) => input.value)
      : []
  }

  itineraryAllowTaxiEnabled() {
    return this.hasItineraryAllowTaxiTarget ? this.itineraryAllowTaxiTarget.checked : false
  }

  savedItineraryModes() {
    try {
      const saved = JSON.parse(localStorage.getItem("transit.modes") || "null")
      return Array.isArray(saved) && saved.length ? saved : null
    } catch (_error) {
      return null
    }
  }

  savedItineraryAllowTaxi() {
    try {
      return localStorage.getItem("transit.allow_taxi") === "1"
    } catch (_error) {
      return false
    }
  }

  // At least one mode stays on; the choice is remembered across pages.
  changeItineraryMode(event) {
    if (!this.selectedItineraryModes().length) event.currentTarget.checked = true
    try {
      localStorage.setItem("transit.modes", JSON.stringify(this.selectedItineraryModes()))
    } catch (_error) {
      // storage unavailable: choice just lasts for this page
    }
  }

  changeItineraryAllowTaxi() {
    try {
      localStorage.setItem("transit.allow_taxi", this.itineraryAllowTaxiEnabled() ? "1" : "0")
    } catch (_error) {
      // storage unavailable: choice just lasts for this page
    }
  }

  itineraryFareText(fare, labels) {
    if (!fare) return ""
    if (fare.kind === "free") return labels.fare_free || ""
    const currency = labels.fare_currency || ""
    const adultLabel = labels.fare_adult || ""
    if (fare.kind === "section") {
      const amount = fare.adult_max && fare.adult_max !== fare.adult ? `${fare.adult}–${fare.adult_max}` : `${fare.adult}`
      return `${labels.fare || ""}：${adultLabel} ${amount} ${currency}`.trim()
    }
    if (fare.kind === "range" && fare.taxi) {
      const amount = fare.adult_max && fare.adult_max !== fare.adult_min ? `${fare.adult_min}–${fare.adult_max}` : `${fare.adult_min}`
      return `${labels.fare_taxi || ""}：${amount} ${currency}`.trim()
    }
    if (fare.kind === "range") {
      const amount = fare.adult_max && fare.adult_max !== fare.adult_min ? `${fare.adult_min}–${fare.adult_max}` : `${fare.adult_min}`
      return `${labels.fare || ""}：${adultLabel} ${amount} ${currency}`.trim()
    }
    return ""
  }

  itineraryMoneyText(total, labels) {
    const currency = labels.fare_currency || ""
    const amount = total.max !== total.min ? `${total.min}–${total.max}` : `${total.min}`
    return total.exact
      ? `${amount} ${currency}`.trim()
      : this.itineraryLabel("fare_estimate", { amount, currency }).trim()
  }

  // Whole-trip fare for every passenger type (electronic-card price, transfer
  // discounts included). A type the data cannot price shows "—", never a guess.
  itineraryFareTotalsNode(itinerary, labels) {
    const totals = itinerary?.fare_totals
    if (!totals) return null
    const passengers = Object.keys(labels.fare_passenger || {}).filter((key) => key in totals)
    if (!passengers.length) return null

    const wrap = document.createElement("div")
    wrap.className = "itinerary-fare-total itinerary-fare-totals"
    const title = document.createElement("p")
    title.className = "itinerary-fare-totals__title"
    title.textContent = labels.fare_totals || ""
    wrap.appendChild(title)

    const list = document.createElement("ul")
    list.className = "itinerary-fare-totals__list"
    let discounted = false
    passengers.forEach((key) => {
      const total = totals[key]
      const item = document.createElement("li")
      item.className = `itinerary-fare-totals__item${total ? "" : " is-unknown"}`
      const who = document.createElement("span")
      who.className = "itinerary-fare-totals__who"
      who.textContent = labels.fare_passenger[key]
      const amount = document.createElement("strong")
      amount.className = "itinerary-fare-totals__amount"
      amount.textContent = total ? this.itineraryMoneyText(total, labels) : "—"
      if (total?.discounted) discounted = true
      item.append(who, amount)
      list.appendChild(item)
    })
    wrap.appendChild(list)

    if (discounted && labels.fare_discount_note) {
      const note = document.createElement("p")
      note.className = "itinerary-fare-totals__note"
      note.textContent = labels.fare_discount_note
      wrap.appendChild(note)
    }
    return wrap
  }

  itineraryFareTotalText(itinerary, labels) {
    const total = itinerary?.fare_total
    if (!total) return ""
    const currency = labels.fare_currency || ""
    const amount = total.adult_max && total.adult_max !== total.adult_min ? `${total.adult_min}–${total.adult_max}` : `${total.adult_min}`
    const priced = total.exact
      ? `${amount} ${currency}`.trim()
      : this.itineraryLabel("fare_estimate", { amount, currency }).trim()
    return `${labels.fare_total || ""}：${priced}`.trim()
  }

  itineraryStages() {
    const stages = this.itineraryCorridor?.stages
    if (Array.isArray(stages) && stages.length) return stages
    return []
  }

  defaultItineraryStagePicks(itineraryIndex) {
    const picks = {}
    this.itineraryStages().forEach((stage, stageIndex) => {
      if (this.isStageCoveredByPicks(stage.id, picks)) return
      const options = this.compatibleStageOptions(stageIndex, picks)
      const match = options.find((option) => (option.itinerary_indexes || []).includes(itineraryIndex))
      picks[stage.id] = (match || options[0])?.id
    })
    return picks
  }

  isStageCoveredByPicks(stageId, picks = this.itineraryStagePicks) {
    return Boolean(this.coveringStageOption(stageId, picks))
  }

  coveringStageOption(stageId, picks = this.itineraryStagePicks) {
    for (const stage of this.itineraryStages()) {
      if (stage.id === stageId) break
      const option = this.itineraryStageOptionById(stage, picks?.[stage.id])
      const covers = option?.covers || []
      if (covers.length > 1 && covers.includes(stageId)) return option
    }
    return null
  }

  itineraryStageOptionById(stage, optionId) {
    return (stage?.options || []).find((option) => option.id === optionId) || null
  }

  selectedStageOptions(upToStageId = null) {
    const picks = []
    for (const stage of this.itineraryStages()) {
      if (this.isStageCoveredByPicks(stage.id)) {
        if (upToStageId && stage.id === upToStageId) break
        continue
      }
      const option = this.itineraryStageOptionById(stage, this.itineraryStagePicks?.[stage.id])
      if (option) picks.push({ stage, option })
      if (upToStageId && stage.id === upToStageId) break
    }
    return picks
  }

  itineraryHubsMatch(left, right) {
    if (!left || !right) return true
    return left === right
  }

  stageOptions(stageIndex) {
    return this.itineraryStages()[stageIndex]?.options || []
  }

  optionContinuesFromPicks(option, parentIds) {
    if (!parentIds.length) return true
    if (Array.isArray(option.continues_from) && option.continues_from.length) {
      return option.continues_from.some((id) => parentIds.includes(id))
    }
    return parentIds.some((parentId) => {
      const parent = this.findStageOptionById(parentId)
      if (!parent) return false
      if (this.itineraryHubsMatch(parent.hub, option.from_hub)) return true
      const prevIndexes = new Set(parent.itinerary_indexes || [])
      return (option.itinerary_indexes || []).some((index) => prevIndexes.has(index))
    })
  }

  // Options that fit the current upstream pick (for defaults / auto-retarget).
  // The UI still lists every option — B-2 stays visible even when A-1 only feeds B-1.
  compatibleStageOptions(stageIndex, picks = this.itineraryStagePicks) {
    const stage = this.itineraryStages()[stageIndex]
    if (!stage) return []
    if (stageIndex === 0) return stage.options || []

    const parentIds = this.selectedParentOptionIds(stageIndex, picks)
    if (!parentIds.length) return stage.options || []

    return (stage.options || []).filter((option) => this.optionContinuesFromPicks(option, parentIds))
  }

  selectedParentOptionIds(stageIndex, picks = this.itineraryStagePicks) {
    const stages = this.itineraryStages()
    const ids = []
    for (let index = 0; index < stageIndex; index += 1) {
      const stage = stages[index]
      if (this.isStageCoveredByPicks(stage.id, picks)) continue
      const option = this.itineraryStageOptionById(stage, picks?.[stage.id])
      if (option?.id) ids.push(option.id)
    }
    // Nearest selected ancestor is enough for continues_from checks.
    return ids.length ? [ ids[ids.length - 1] ] : []
  }

  findStageOptionById(optionId) {
    for (const stage of this.itineraryStages()) {
      const option = this.itineraryStageOptionById(stage, optionId)
      if (option) return option
    }
    return null
  }

  itineraryCompatibleIndexes(upToStageId = null) {
    const picks = this.selectedStageOptions(upToStageId)
    if (!picks.length) return new Set((this.itineraryPayload || []).map((_, index) => index))

    let indexes = null
    picks.forEach(({ option }) => {
      const set = new Set(option.itinerary_indexes || [])
      indexes = indexes
        ? new Set([ ...indexes ].filter((index) => set.has(index)))
        : set
    })
    return indexes || new Set()
  }

  resolveSelectedItinerary() {
    const picks = this.selectedStageOptions()
    if (!picks.length) return this.itineraryPayload?.[this.itinerarySelectedIndex] || null

    const intersection = [ ...this.itineraryCompatibleIndexes() ]
    if (intersection.length) {
      this.itineraryStitched = null
      const preferred = intersection.includes(this.itinerarySelectedIndex)
        ? this.itinerarySelectedIndex
        : intersection[0]
      return this.itineraryPayload[preferred]
    }

    this.itineraryStitched = this.stitchStageOptions(picks.map((row) => row.option))
    return this.itineraryStitched
  }

  stitchStageOptions(options) {
    const legs = options.flatMap((option) =>
      (option.legs || []).map((leg) => this.cloneItineraryLeg(leg))
    )
    this.cascadeStitchedTimes(legs)
    const depart = legs[0]?.board_at
    const arrive = legs[legs.length - 1]?.alight_at
    const rides = legs.filter((leg) => leg.kind === "ride")
    return {
      profile: "mix",
      depart_at: depart,
      arrive_at: arrive,
      duration_minutes: Math.max(0, this.itineraryDeltaMinutes(depart, arrive)),
      transfers: Math.max(0, rides.length - 1),
      walk_minutes: legs.reduce((sum, leg) => sum + (leg.kind === "walk" ? Number(leg.minutes) || 0 : 0), 0),
      legs
    }
  }

  cloneItineraryLeg(leg) {
    return {
      ...leg,
      from: leg.from && typeof leg.from === "object" ? { ...leg.from } : { name: leg.from },
      to: leg.to && typeof leg.to === "object" ? { ...leg.to } : { name: leg.to },
      geometry: Array.isArray(leg.geometry) ? leg.geometry.map((point) => [ ...point ]) : leg.geometry,
      stops: Array.isArray(leg.stops) ? leg.stops.map((stop) => ({ ...stop })) : leg.stops,
      departures: Array.isArray(leg.departures) ? leg.departures.map((row) => ({ ...row })) : leg.departures
    }
  }

  cascadeStitchedTimes(legs) {
    for (let index = 1; index < legs.length; index += 1) {
      const previous = legs[index - 1]
      const leg = legs[index]
      const readyIso = this.shiftItineraryIso(previous.alight_at, leg.kind === "walk" ? 0 : 2)
      const ready = Date.parse(readyIso)
      if (Number.isNaN(ready)) continue

      if (leg.kind === "walk") {
        const walk = Math.max(0, Number(leg.minutes) || this.itineraryDeltaMinutes(leg.board_at, leg.alight_at))
        leg.board_at = previous.alight_at
        leg.alight_at = this.shiftItineraryIso(previous.alight_at, walk)
        leg.minutes = walk
        continue
      }

      if (Array.isArray(leg.departures) && leg.departures.length) {
        const nextIndex = leg.departures.findIndex((row) => Date.parse(row.board_at) >= ready)
        const chosenIndex = nextIndex >= 0 ? nextIndex : leg.departures.length - 1
        const trip = leg.departures[chosenIndex]
        const delta = this.itineraryDeltaMinutes(leg.board_at, trip.board_at)
        leg.board_at = trip.board_at
        leg.alight_at = trip.alight_at
        if (trip.train_number) leg.train_number = trip.train_number
        leg.departures.forEach((row, tripIndex) => { row.chosen = tripIndex === chosenIndex })
        if (Array.isArray(leg.stops) && delta) {
          leg.stops.forEach((stop) => { stop.time = this.shiftItineraryIso(stop.time, delta) })
        }
        continue
      }

      const span = Math.max(0, Number(leg.minutes) || this.itineraryDeltaMinutes(leg.board_at, leg.alight_at))
      if (Date.parse(leg.board_at) < ready) {
        leg.board_at = readyIso
        leg.alight_at = this.shiftItineraryIso(readyIso, span)
      }
    }
  }

  pickItineraryStageOption(stageId, optionId) {
    this.itineraryStagePicks = { ...(this.itineraryStagePicks || {}), [stageId]: optionId }
    const stages = this.itineraryStages()
    const stageIndex = stages.findIndex((stage) => stage.id === stageId)
    const chosen = this.itineraryStageOptionById(stages[stageIndex], optionId)
    if (stageIndex > 0 && chosen) this.alignUpstreamPicksToOption(stageIndex, chosen)

    stages.forEach((stage, index) => {
      if (index <= stageIndex) return
      if (this.isStageCoveredByPicks(stage.id)) {
        delete this.itineraryStagePicks[stage.id]
        return
      }
      const options = this.compatibleStageOptions(index)
      const current = this.itineraryStageOptionById(stage, this.itineraryStagePicks[stage.id])
      if (current && options.some((option) => option.id === current.id)) return
      if (options[0]) this.itineraryStagePicks[stage.id] = options[0].id
      else delete this.itineraryStagePicks[stage.id]
    })

    const intersection = [ ...this.itineraryCompatibleIndexes() ]
    const nextIndex = intersection.includes(this.itinerarySelectedIndex)
      ? this.itinerarySelectedIndex
      : (intersection[0] ?? this.selectedStageOptions()[0]?.option?.itinerary_indexes?.[0] ?? this.itinerarySelectedIndex)
    this.renderItineraryResults()
    this.drawItinerary(nextIndex, { fit: false })
  }

  // Choosing B-2 while A-1 is selected flips A to a parent listed on continues_from.
  alignUpstreamPicksToOption(stageIndex, option) {
    const parents = Array.isArray(option.continues_from) ? option.continues_from : []
    if (!parents.length) return
    if (this.optionContinuesFromPicks(option, this.selectedParentOptionIds(stageIndex))) return

    const stages = this.itineraryStages()
    for (let index = stageIndex - 1; index >= 0; index -= 1) {
      const stage = stages[index]
      if (this.isStageCoveredByPicks(stage.id)) continue
      const match = (stage.options || []).find((row) => parents.includes(row.id))
      if (!match) continue
      this.itineraryStagePicks[stage.id] = match.id
      this.alignUpstreamPicksToOption(index, match)
      return
    }
  }

  renderItineraryResults() {
    if (!this.hasItineraryResultsTarget) return
    const labels = this.itineraryLabels()
    const selected = this.itinerarySelectedIndex
    const stages = this.itineraryStages()
    const foldState = this.itineraryFoldState()
    this.itineraryResultsTarget.replaceChildren()

    if (stages.length) {
      this.renderCorridorStages(stages, selected, labels, foldState)
      return
    }

    this.itineraryPayload.forEach((itinerary, index) => {
      const item = document.createElement("li")
      item.className = "itinerary-result-card"
      const fold = document.createElement("details")
      fold.className = "itinerary-result-fold"
      fold.open = index === selected
      const summary = document.createElement("summary")
      summary.className = "itinerary-result-fold__summary"
      if (index === selected) summary.classList.add("is-active")
      const title = document.createElement("span")
      title.className = "itinerary-result__title"
      const profile = labels.profiles?.[itinerary.profile] || ""
      const later = itinerary.later && labels.later ? `${labels.later} · ` : ""
      title.textContent = `${later}${profile} · ${this.itineraryLabel("minutes", { count: itinerary.duration_minutes })}`
      summary.appendChild(title)
      const when = document.createElement("span")
      when.className = "itinerary-result__when"
      const arriveClock = this.itineraryClock(itinerary.arrive_at)
      if (arriveClock) {
        when.textContent = `${this.itineraryClock(itinerary.depart_at)} → ${this.itineraryLabel("arrive", { time: arriveClock })}`
        summary.appendChild(when)
      }
      if (itinerary.motion_sickness_km) {
        const sick = document.createElement("span")
        sick.className = "itinerary-result__sick"
        sick.textContent = this.itineraryLabel("motion_sickness_badge", { km: itinerary.motion_sickness_km })
        summary.appendChild(sick)
      }
      fold.appendChild(summary)
      const detail = document.createElement("div")
      detail.className = "itinerary-detail"
      detail.dataset.index = String(index)
      if (index === selected) this.fillItinerarySegmentDetail(detail, index, labels)
      fold.appendChild(detail)
      summary.addEventListener("click", (event) => {
        if (this.itinerarySelectedIndex !== index) {
          event.preventDefault()
          this.drawItinerary(index, { fit: false })
        }
      })
      item.appendChild(fold)
      this.itineraryResultsTarget.appendChild(item)
    })
  }

  renderCorridorStages(stages, selected, labels, foldState) {
    stages.forEach((stage, stageIndex) => {
      const covered = this.isStageCoveredByPicks(stage.id)
      const options = this.stageOptions(stageIndex)
      const linkedIds = covered
        ? new Set()
        : new Set(this.compatibleStageOptions(stageIndex).map((option) => option.id))
      const pickedId = this.itineraryStagePicks?.[stage.id]
      let picked = options.find((option) => option.id === pickedId)
      if (!covered && picked && linkedIds.size && !linkedIds.has(picked.id)) {
        picked = options.find((option) => linkedIds.has(option.id)) || picked
      }
      if (!covered && !picked) picked = options[0]
      if (!covered && picked && this.itineraryStagePicks?.[stage.id] !== picked.id) {
        this.itineraryStagePicks = { ...(this.itineraryStagePicks || {}), [stage.id]: picked.id }
      }

      const wrap = document.createElement("li")
      const choice = options.length > 1
      wrap.className = `itinerary-segment itinerary-segment--stage${choice ? " itinerary-segment--choice" : " itinerary-segment--shared"}${covered ? " is-covered" : ""}`
      wrap.dataset.stageId = stage.id
      if (covered) wrap.dataset.covered = "true"

      // Spanned stages (B under A+B) stay visible but inactive; D/E/F/… always remain.
      if (covered) {
        const coverPick = this.coveringStageOption(stage.id)
        const header = this.itinerarySegmentHeader({
          id: stage.id,
          title: stage.title
        })
        wrap.appendChild(header)
        const note = document.createElement("p")
        note.className = "itinerary-segment__legs"
        note.textContent = coverPick
          ? this.itineraryLabel("stage_covered", { id: coverPick.id })
          : stage.title
        if (note.textContent) wrap.appendChild(note)
        this.itineraryResultsTarget.appendChild(wrap)
        return
      }

      const displayId = picked?.covers?.length > 1 ? picked.id : stage.id
      if (!choice) {
        const header = this.itinerarySegmentHeader({ id: displayId, title: stage.title })
        wrap.appendChild(header)
        const summary = document.createElement("p")
        summary.className = "itinerary-segment__legs"
        summary.textContent = this.itineraryLegNames(picked?.legs)
        if (summary.textContent) wrap.appendChild(summary)
        this.itineraryResultsTarget.appendChild(wrap)
        return
      }

      wrap.appendChild(this.itinerarySegmentHeader({ id: stage.id, title: stage.title }))
      const fold = document.createElement("details")
      fold.className = "itinerary-options-fold"
      fold.dataset.role = "itinerary-options"
      fold.dataset.stageId = stage.id
      const openKey = `options:${stage.id}`
      fold.open = foldState[openKey] ?? true
      const summary = document.createElement("summary")
      summary.className = "itinerary-options-fold__summary"
      summary.dataset.role = "itinerary-options-summary"
      this.refreshItineraryStageSummary(summary, stage, picked, labels)
      fold.appendChild(summary)

      const list = document.createElement("ul")
      list.className = "itinerary-options"
      options.forEach((option) => {
        const item = document.createElement("li")
        item.className = "itinerary-options__item"
        item.appendChild(this.itineraryStageOptionButton(
          stage,
          option,
          picked?.id === option.id,
          labels,
          linkedIds.size ? linkedIds.has(option.id) : true
        ))
        list.appendChild(item)
      })
      fold.appendChild(list)
      wrap.appendChild(fold)
      this.itineraryResultsTarget.appendChild(wrap)
    })

    const detailItem = document.createElement("li")
    detailItem.className = "itinerary-segment itinerary-segment--detail"
    const detailFold = document.createElement("details")
    detailFold.className = "itinerary-detail-fold"
    detailFold.dataset.role = "itinerary-detail-fold"
    detailFold.open = foldState.detail ?? true
    const detailSummary = document.createElement("summary")
    detailSummary.className = "itinerary-detail-fold__summary"
    detailSummary.textContent = labels.details || ""
    detailFold.appendChild(detailSummary)
    const detail = document.createElement("div")
    detail.className = "itinerary-detail"
    detail.dataset.role = "itinerary-detail"
    this.fillItinerarySegmentDetail(detail, selected, labels, this.resolveSelectedItinerary())
    detailFold.appendChild(detail)
    detailItem.appendChild(detailFold)
    this.itineraryResultsTarget.appendChild(detailItem)
  }

  itineraryFoldState() {
    if (!this.hasItineraryResultsTarget) return {}
    const state = {}
    this.itineraryResultsTarget.querySelectorAll('[data-role="itinerary-options"]').forEach((fold) => {
      if (fold.dataset.stageId) state[`options:${fold.dataset.stageId}`] = fold.open
    })
    const detail = this.itineraryResultsTarget.querySelector('[data-role="itinerary-detail-fold"]')
    if (detail) state.detail = detail.open
    return state
  }

  itineraryStageOptionButton(stage, option, active, labels = {}, linked = true) {
    const button = document.createElement("button")
    button.type = "button"
    button.className = `itinerary-segment__button${active ? " is-active" : ""}${linked ? "" : " is-unlinked"}`
    button.dataset.stageId = stage.id || ""
    button.dataset.optionId = option.id || ""
    button.dataset.indexes = (option.itinerary_indexes || []).join(",")
    button.appendChild(this.itinerarySegmentHeader({ id: option.id, title: option.title }))
    if (Array.isArray(option.continues_from) && option.continues_from.length) {
      const cont = document.createElement("span")
      cont.className = "itinerary-segment__continues"
      const ids = option.continues_from.join(labels.list_sep || "、")
      cont.textContent = labels.continues_from
        ? this.itineraryLabel("continues_from", { ids })
        : `接續 ${ids}`
      button.appendChild(cont)
    }
    const summary = document.createElement("span")
    summary.className = "itinerary-segment__legs"
    summary.textContent = this.itineraryLegNames(option.legs)
    if (summary.textContent) button.appendChild(summary)
    button.addEventListener("click", () => this.pickItineraryStageOption(stage.id, option.id))
    return button
  }

  itineraryLegNames(legs) {
    return (legs || [])
      .filter((leg) => leg.kind === "ride")
      .map((leg) => leg.name)
      .filter(Boolean)
      .join(" → ")
  }

  refreshItineraryStageSummary(node, stage, picked, labels) {
    if (!node) return
    const title = document.createElement("span")
    title.className = "itinerary-options-fold__title"
    title.textContent = labels.options || ""
    const pickedLabel = document.createElement("span")
    pickedLabel.className = "itinerary-options-fold__picked"
    const label = picked ? [ picked.id, picked.title ].filter(Boolean).join(" ") : stage.title
    pickedLabel.textContent = labels.options_selected
      ? this.itineraryLabel("options_selected", { label })
      : label
    node.replaceChildren(title, pickedLabel)
    if (!picked) return
    const meta = document.createElement("span")
    meta.className = "itinerary-options-fold__meta"
    meta.textContent = this.itineraryLegNames(picked.legs)
    if (meta.textContent) node.appendChild(meta)
  }

  itinerarySegmentHeader(segment) {
    const header = document.createElement("div")
    header.className = "itinerary-segment__header"
    const badge = document.createElement("span")
    badge.className = "itinerary-segment__id"
    badge.textContent = segment.id || ""
    const title = document.createElement("span")
    title.className = "itinerary-segment__title"
    title.textContent = segment.title || ""
    header.append(badge, title)
    return header
  }

  fillItinerarySegmentDetail(node, itineraryIndex, labels, itinerary = null) {
    node.replaceChildren()
    const trip = itinerary || this.itineraryPayload[itineraryIndex]
    const totalsNode = this.itineraryFareTotalsNode(trip, labels)
    const totalText = totalsNode ? "" : this.itineraryFareTotalText(trip, labels)
    if (totalsNode) node.appendChild(totalsNode)
    if (totalText) {
      const total = document.createElement("p")
      total.className = "itinerary-leg__note itinerary-fare-total"
      total.textContent = totalText
      node.appendChild(total)
    }
    ;(trip?.legs || []).forEach((leg, legIndex) => {
      node.appendChild(this.itineraryLegDetail(leg, labels, itineraryIndex, legIndex))
    })
  }

  renderItineraryDetail(index) {
    if (!this.hasItineraryResultsTarget) return
    const labels = this.itineraryLabels()
    const stages = this.itineraryStages()
    if (stages.length) {
      const detail = this.itineraryResultsTarget.querySelector('[data-role="itinerary-detail"]')
      if (detail) this.fillItinerarySegmentDetail(detail, index, labels, this.resolveSelectedItinerary())
      this.itineraryResultsTarget.querySelectorAll(".itinerary-segment__button").forEach((button) => {
        const stageId = button.dataset.stageId
        button.classList.toggle("is-active", Boolean(stageId) && button.dataset.optionId === this.itineraryStagePicks?.[stageId])
      })
      stages.forEach((stage, stageIndex) => {
        const fold = this.itineraryResultsTarget.querySelector(
          `[data-role="itinerary-options"][data-stage-id="${stage.id}"]`
        )
        if (!fold) return
        const pickId = this.itineraryStagePicks?.[stage.id]
        const picked = this.compatibleStageOptions(stageIndex).find((option) => option.id === pickId)
          || this.itineraryStageOptionById(stage, pickId)
        this.refreshItineraryStageSummary(
          fold.querySelector('[data-role="itinerary-options-summary"]'),
          stage,
          picked,
          labels
        )
      })
      return
    }

    this.itineraryResultsTarget.querySelectorAll(".itinerary-result-fold").forEach((fold) => {
      const detail = fold.querySelector(".itinerary-detail")
      const selected = detail?.dataset.index === String(index)
      fold.open = selected
      fold.querySelector("summary")?.classList.toggle("is-active", selected)
      if (!selected || !detail) return
      detail.replaceChildren()
      const itinerary = this.itineraryPayload[index]
      ;(itinerary?.legs || []).forEach((leg, legIndex) => {
        detail.appendChild(this.itineraryLegDetail(leg, labels, index, legIndex))
      })
    })
  }

  itineraryLegDetail(leg, labels, itineraryIndex, legIndex) {
    const block = document.createElement("section")
    block.className = "itinerary-leg"
    const heading = document.createElement("p")
    heading.className = "itinerary-leg__title"
    const train = leg.train_number ? ` ${leg.train_number}` : ""
    heading.textContent = `${this.itineraryClock(leg.board_at)} ${leg.name || ""}${train}`.trim()
    block.appendChild(heading)
    const places = document.createElement("p")
    places.className = "itinerary-leg__places"
    places.textContent = `${leg.from?.name || ""} → ${leg.to?.name || ""} · ${this.itineraryClock(leg.alight_at)}`
    block.appendChild(places)
    if (leg.motion_sickness?.stretches?.length) {
      const sick = document.createElement("p")
      sick.className = "itinerary-leg__note itinerary-leg__sick"
      const ranges = leg.motion_sickness.stretches.map((stretch) => `${stretch.from_km}–${stretch.to_km}`).join("、")
      sick.textContent = this.itineraryLabel("motion_sickness_note", { km: leg.motion_sickness.km, ranges })
      block.appendChild(sick)
    }
    if (leg.headway_minutes) {
      const headway = document.createElement("p")
      headway.className = "itinerary-leg__note"
      headway.textContent = this.itineraryLabel("headway_every", { count: leg.headway_minutes })
      block.appendChild(headway)
    }
    const fareText = this.itineraryFareText(leg.fare, labels)
    if (fareText) {
      const fare = document.createElement("p")
      fare.className = "itinerary-leg__note itinerary-leg__fare"
      fare.textContent = fareText
      block.appendChild(fare)
      if (leg.fare?.taxi && labels.fare_taxi_note) {
        const note = document.createElement("p")
        note.className = "itinerary-leg__note"
        note.textContent = labels.fare_taxi_note
        block.appendChild(note)
      }
    }
    if (Array.isArray(leg.stops) && leg.stops.length) {
      const fold = document.createElement("details")
      fold.className = "itinerary-stops-fold"
      const caption = document.createElement("summary")
      caption.className = "itinerary-stops-fold__summary"
      caption.textContent = labels.stops || ""
      fold.appendChild(caption)
      const list = document.createElement("ol")
      list.className = "itinerary-stops"
      leg.stops.forEach((stop) => {
        const item = document.createElement("li")
        item.textContent = `${this.itineraryClock(stop.time)} ${stop.name || ""}`.trim()
        list.appendChild(item)
      })
      fold.appendChild(list)
      block.appendChild(fold)
    }
    if (Array.isArray(leg.departures) && leg.departures.length > 1) {
      const caption = document.createElement("p")
      caption.className = "itinerary-leg__note"
      caption.textContent = labels.trains || ""
      block.appendChild(caption)
      const list = document.createElement("div")
      list.className = "itinerary-trains"
      list.setAttribute("role", "list")
      leg.departures.forEach((trip, tripIndex) => {
        const item = document.createElement("button")
        item.type = "button"
        item.className = `itinerary-train${trip.chosen ? " is-chosen" : ""}`
        item.setAttribute("role", "listitem")
        const number = trip.train_number ? `${trip.train_number} ` : ""
        item.textContent = `${number}${this.itineraryClock(trip.board_at)}–${this.itineraryClock(trip.alight_at)}`
        item.addEventListener("click", (event) => {
          event.stopPropagation()
          this.selectItineraryDeparture(itineraryIndex, legIndex, tripIndex)
        })
        list.appendChild(item)
      })
      block.appendChild(list)
      if (leg.departures_omitted) {
        const more = document.createElement("p")
        more.className = "itinerary-leg__note"
        more.textContent = this.itineraryLabel("more_trains", { count: leg.departures_omitted })
        block.appendChild(more)
      }
    }
    return block
  }

  selectItineraryDeparture(itineraryIndex, legIndex, tripIndex) {
    const itinerary = this.itineraryPayload?.[itineraryIndex]
    const leg = itinerary?.legs?.[legIndex]
    const trip = leg?.departures?.[tripIndex]
    if (!itinerary || !leg || !trip || trip.chosen) return

    const delta = this.itineraryDeltaMinutes(leg.board_at, trip.board_at)
    leg.board_at = trip.board_at
    leg.alight_at = trip.alight_at
    if (trip.train_number) leg.train_number = trip.train_number
    else delete leg.train_number
    leg.departures.forEach((row, index) => { row.chosen = index === tripIndex })
    if (Array.isArray(leg.stops) && delta) {
      leg.stops.forEach((stop) => {
        stop.time = this.shiftItineraryIso(stop.time, delta)
      })
    }
    this.cascadeItineraryTimes(itinerary, legIndex)
    itinerary.arrive_at = itinerary.legs[itinerary.legs.length - 1]?.alight_at || itinerary.arrive_at
    itinerary.duration_minutes = Math.max(
      0,
      this.itineraryDeltaMinutes(itinerary.depart_at, itinerary.arrive_at)
    )
    this.itinerarySelectedIndex = itineraryIndex
    const scrollRoot = this.itineraryScrollRoot()
    const scrollTop = scrollRoot?.scrollTop ?? 0
    this.renderItineraryResults()
    if (scrollRoot) scrollRoot.scrollTop = scrollTop
    this.drawItinerary(itineraryIndex, { fit: false })
  }

  itineraryScrollRoot() {
    const start = this.itineraryResultsTarget
    if (!start) return null
    let node = start
    while (node && node !== document.body) {
      const style = window.getComputedStyle(node)
      if (/(auto|scroll)/.test(style.overflowY) && node.scrollHeight > node.clientHeight + 1) {
        return node
      }
      node = node.parentElement
    }
    return start
  }

  cascadeItineraryTimes(itinerary, fromLegIndex) {
    const legs = itinerary.legs || []
    for (let index = fromLegIndex + 1; index < legs.length; index += 1) {
      const previous = legs[index - 1]
      const leg = legs[index]
      const readyMs = Date.parse(previous.alight_at)
      if (Number.isNaN(readyMs)) break

      if (leg.kind === "walk") {
        const walk = Math.max(0, Number(leg.minutes) || 0)
        leg.board_at = previous.alight_at
        leg.alight_at = this.shiftItineraryIso(previous.alight_at, walk)
        continue
      }

      const transferReady = this.shiftItineraryIso(previous.alight_at, 2)
      const ready = Date.parse(transferReady)
      if (Array.isArray(leg.departures) && leg.departures.length) {
        const nextIndex = leg.departures.findIndex((row) => Date.parse(row.board_at) >= ready)
        const chosenIndex = nextIndex >= 0 ? nextIndex : leg.departures.length - 1
        const trip = leg.departures[chosenIndex]
        const delta = this.itineraryDeltaMinutes(leg.board_at, trip.board_at)
        leg.board_at = trip.board_at
        leg.alight_at = trip.alight_at
        if (trip.train_number) leg.train_number = trip.train_number
        else delete leg.train_number
        leg.departures.forEach((row, rowIndex) => { row.chosen = rowIndex === chosenIndex })
        if (Array.isArray(leg.stops) && delta) {
          leg.stops.forEach((stop) => {
            stop.time = this.shiftItineraryIso(stop.time, delta)
          })
        }
        continue
      }

      if (leg.headway_minutes > 0) {
        const every = Number(leg.headway_minutes)
        const ride = Math.max(0, Number(leg.minutes) || 0)
        let boardMinutes = this.itineraryMinutesOf(transferReady)
        const rem = boardMinutes % every
        if (rem) boardMinutes += every - rem
        const boardAt = this.itineraryIsoFromMinutes(transferReady, boardMinutes)
        const delta = this.itineraryDeltaMinutes(leg.board_at, boardAt)
        leg.board_at = boardAt
        leg.alight_at = this.shiftItineraryIso(boardAt, ride)
        if (Array.isArray(leg.stops) && delta) {
          leg.stops.forEach((stop) => {
            stop.time = this.shiftItineraryIso(stop.time, delta)
          })
        }
      }
    }
  }

  itineraryDeltaMinutes(from, to) {
    const start = Date.parse(from)
    const end = Date.parse(to)
    if (Number.isNaN(start) || Number.isNaN(end)) return 0
    return Math.round((end - start) / 60000)
  }

  itineraryMinutesOf(value) {
    if (typeof value !== "string" || value.length < 16) return 0
    return Number(value.slice(11, 13)) * 60 + Number(value.slice(14, 16))
  }

  itineraryIsoFromMinutes(template, minutes) {
    if (typeof template !== "string" || template.length < 16) return template
    const days = Math.floor(minutes / 1440)
    const clock = ((minutes % 1440) + 1440) % 1440
    let date = template.slice(0, 10)
    if (days) {
      const base = Date.parse(`${date}T00:00:00Z`)
      date = new Date(base + days * 86400000).toISOString().slice(0, 10)
    }
    const hh = String(Math.floor(clock / 60)).padStart(2, "0")
    const mm = String(clock % 60).padStart(2, "0")
    return `${date}T${hh}:${mm}${template.slice(16)}`
  }

  shiftItineraryIso(value, deltaMinutes) {
    if (!deltaMinutes || typeof value !== "string" || value.length < 16) return value
    return this.itineraryIsoFromMinutes(value, this.itineraryMinutesOf(value) + deltaMinutes)
  }

  itineraryClock(value) {
    return typeof value === "string" && value.length >= 16 ? value.slice(11, 16) : ""
  }

  drawItinerary(index, { fit = true } = {}) {
    this.itinerarySelectedIndex = index
    const itinerary = this.itineraryStages().length
      ? (this.resolveSelectedItinerary() || this.itineraryPayload?.[index])
      : this.itineraryPayload?.[index]
    if (!itinerary || !this.map || !window.L) return
    const L = window.L
    this.clearItinerary()
    // Dedicated SVG pane so walk dash animation / soft halos stay crisp even when
    // the main map prefers Canvas for bus-scale layers.
    if (!this.itineraryRenderer) {
      this.itineraryRenderer = L.svg({ padding: 0.6 })
    }
    this.itineraryLayer = L.layerGroup().addTo(this.map)
    const bounds = []
    const legs = itinerary.legs || []
    legs.forEach((leg) => {
      const latlngs = this.itineraryLegLatLngs(leg)
      if (latlngs.length < 2) return
      this.drawItineraryLegPath(leg, latlngs)
      this.drawMotionSicknessStretches(leg)
      latlngs.forEach((point) => bounds.push(point))
    })
    this.drawItineraryEndpoints(legs, bounds)
    this.drawItineraryTripStops()
    this.itineraryResultsTarget?.querySelectorAll(".itinerary-result").forEach((button) => {
      button.classList.toggle("itinerary-result--active", button.dataset.index === String(index))
    })
    this.renderItineraryDetail(index)
    if (fit && bounds.length) this.map.fitBounds(bounds, { padding: [ 48, 48 ], maxZoom: 15 })
  }

  // Winding stretches get a red dashed overlay on top of the leg line.
  drawMotionSicknessStretches(leg) {
    const L = window.L
    const stretches = leg.motion_sickness?.stretches
    if (!Array.isArray(stretches) || !this.itineraryLayer) return
    stretches.forEach((stretch) => {
      if (!Array.isArray(stretch.geometry) || stretch.geometry.length < 2) return
      this.itineraryLayer.addLayer(L.polyline(stretch.geometry, {
        renderer: this.itineraryRenderer,
        color: "#dc2626",
        weight: 3,
        opacity: 0.95,
        dashArray: "2 8",
        lineCap: "round",
        lineJoin: "round",
        interactive: false,
        className: "itinerary-line itinerary-line--curvy"
      }))
    })
  }

  drawItineraryLegPath(leg, latlngs) {
    const L = window.L
    const renderer = this.itineraryRenderer
    const walk = leg.kind === "walk" && !leg.shuttle
    const bike = leg.mode === "bike"
    if (leg.shuttle) {
      // Taxi / shuttle hop: solid amber road line (walking stays dotted).
      this.itineraryLayer.addLayer(L.polyline(latlngs, {
        renderer,
        color: "#78350f",
        weight: 10,
        opacity: 0.22,
        lineCap: "round",
        lineJoin: "round",
        interactive: false,
        className: "itinerary-line itinerary-line--taxi-halo"
      }))
      this.itineraryLayer.addLayer(L.polyline(latlngs, {
        renderer,
        color: "#f59e0b",
        weight: 6,
        opacity: 0.98,
        lineCap: "round",
        lineJoin: "round",
        className: "itinerary-line itinerary-line--taxi"
      }))
      return
    }
    if (walk) {
      this.itineraryLayer.addLayer(L.polyline(latlngs, {
        renderer,
        color: "#ecfdf5",
        weight: 9,
        opacity: 0.92,
        lineCap: "round",
        lineJoin: "round",
        interactive: false,
        className: "itinerary-line itinerary-line--walk-halo"
      }))
      this.itineraryLayer.addLayer(L.polyline(latlngs, {
        renderer,
        color: "#0f766e",
        weight: 4.5,
        opacity: 1,
        dashArray: "1.8 11",
        lineCap: "round",
        lineJoin: "round",
        className: "itinerary-line itinerary-line--walk"
      }))
      return
    }

    if (bike) {
      const color = leg.color || "#16a34a"
      this.itineraryLayer.addLayer(L.polyline(latlngs, {
        renderer,
        color: "#052e16",
        weight: 10,
        opacity: 0.22,
        lineCap: "round",
        lineJoin: "round",
        interactive: false,
        className: "itinerary-line itinerary-line--bike-halo"
      }))
      this.itineraryLayer.addLayer(L.polyline(latlngs, {
        renderer,
        color,
        weight: 6,
        opacity: 0.98,
        lineCap: "round",
        lineJoin: "round",
        className: "itinerary-line itinerary-line--bike"
      }))
      this.itineraryLayer.addLayer(L.polyline(latlngs, {
        renderer,
        color: "#f0fdf4",
        weight: 1.75,
        opacity: 0.9,
        dashArray: "10 14",
        lineCap: "round",
        lineJoin: "round",
        interactive: false,
        className: "itinerary-line itinerary-line--bike-lane"
      }))
      return
    }

    this.itineraryLayer.addLayer(L.polyline(latlngs, {
      renderer,
      color: leg.color || "#2563eb",
      weight: 5,
      opacity: 0.92,
      lineCap: "round",
      lineJoin: "round",
      className: "itinerary-line"
    }))
  }

  itineraryLegLatLngs(leg) {
    const fromGeometry = (leg.geometry || []).filter((point) => Array.isArray(point) && point.length >= 2)
    if (fromGeometry.length >= 2) return fromGeometry
    const from = leg.from
    const to = leg.to
    if (from?.lat != null && from?.lon != null && to?.lat != null && to?.lon != null) {
      return [ [ from.lat, from.lon ], [ to.lat, to.lon ] ]
    }
    return []
  }

  drawItineraryEndpoints(legs, bounds) {
    if (!this.itineraryLayer || !window.L || !legs.length) return
    const L = window.L
    const labels = this.itineraryLabels()
    const first = legs[0]
    const last = legs[legs.length - 1]
    const origin = this.itineraryPointLatLng(first?.from) || this.itineraryLegLatLngs(first)[0]
    const destination = this.itineraryPointLatLng(last?.to)
      || this.itineraryLegLatLngs(last).slice(-1)[0]
    if (origin) {
      bounds.push(origin)
      this.itineraryLayer.addLayer(this.itineraryEndpointMarker(origin, {
        kind: "origin",
        name: first?.from?.name || labels.origin || "",
        label: this.itineraryTrip ? this.itineraryStopLetter(this.itineraryTripLeg || 0) : "A"
      }))
    }
    if (destination) {
      bounds.push(destination)
      this.itineraryLayer.addLayer(this.itineraryEndpointMarker(destination, {
        kind: "destination",
        name: last?.to?.name || labels.destination || "",
        label: this.itineraryTrip ? this.itineraryStopLetter((this.itineraryTripLeg || 0) + 1) : "B"
      }))
    }

    // Transfer / board points between rides (skip pure walk endpoints already covered).
    const transferSeen = new Set()
    legs.forEach((leg, index) => {
      if (leg.kind !== "ride") return
      const board = this.itineraryPointLatLng(leg.from)
      const alight = this.itineraryPointLatLng(leg.to)
      if (leg.mode === "bike") {
        if (board) {
          bounds.push(board)
          this.itineraryLayer.addLayer(this.itineraryBikeStationMarker(board, {
            name: leg.from?.name || "",
            role: "pickup",
            bikes: leg.bikes_at_pickup
          }))
        }
        if (alight) {
          bounds.push(alight)
          this.itineraryLayer.addLayer(this.itineraryBikeStationMarker(alight, {
            name: leg.to?.name || "",
            role: "drop",
            docks: leg.docks_at_drop
          }))
        }
        return
      }
      if (board && index > 0) {
        this.addItineraryTransferMarker(board, leg.from?.name, leg.color, transferSeen)
      }
      if (alight && index < legs.length - 1) {
        this.addItineraryTransferMarker(alight, leg.to?.name, leg.color, transferSeen)
      }
      this.addItineraryStopMarkers(leg)
    })
    this.bindItineraryStopZoom()
  }

  // Transfer / change points are always labelled with the station name. The
  // alight of one ride and the board of the next are usually the same place,
  // so draw it once.
  addItineraryTransferMarker(latlng, name, color, seen) {
    const L = window.L
    const label = String(name || "")
    const key = `${label}|${latlng[0].toFixed(4)}|${latlng[1].toFixed(4)}`
    if (seen.has(key)) return
    seen.add(key)
    this.itineraryLayer.addLayer(L.marker(latlng, {
      interactive: true,
      keyboard: false,
      zIndexOffset: 560,
      icon: L.divIcon({
        className: "itinerary-transfer",
        html: `<span class="itinerary-transfer__dot" style="background:${this.escapeHtml(color || "#2563eb")}"></span><span class="itinerary-transfer__name">${this.escapeHtml(label)}</span>`,
        iconSize: [ 140, 18 ],
        iconAnchor: [ 8, 9 ]
      })
    }).bindTooltip(label, { direction: "top", opacity: 0.9 }))
  }

  // Stops between boarding and alighting: small dots at moderate zoom, names
  // only once zoomed in (see bindItineraryStopZoom + .itinerary-stop CSS).
  addItineraryStopMarkers(leg) {
    if (leg.kind !== "ride" || leg.mode === "bike" || !Array.isArray(leg.stops)) return
    const L = window.L
    leg.stops.slice(1, -1).forEach((stop) => {
      const latlng = this.itineraryPointLatLng(stop)
      if (!latlng || Number.isNaN(latlng[0]) || Number.isNaN(latlng[1])) return
      const name = String(stop.name || "")
      this.itineraryLayer.addLayer(L.marker(latlng, {
        interactive: true,
        keyboard: false,
        zIndexOffset: 300,
        icon: L.divIcon({
          className: "itinerary-stop",
          html: `<span class="itinerary-stop__dot" style="border-color:${this.escapeHtml(leg.color || "#2563eb")}"></span><span class="itinerary-stop__name">${this.escapeHtml(name)}</span>`,
          iconSize: [ 120, 14 ],
          iconAnchor: [ 5, 7 ]
        })
      }).bindTooltip(name, { direction: "top", opacity: 0.9 }))
    })
  }

  bindItineraryStopZoom() {
    if (!this.map) return
    if (!this.onItineraryStopZoom) {
      this.onItineraryStopZoom = () => this.syncItineraryStopZoom()
      this.map.on("zoomend", this.onItineraryStopZoom)
    }
    this.syncItineraryStopZoom()
  }

  syncItineraryStopZoom() {
    const container = this.map?.getContainer?.()
    if (!container) return
    const zoom = this.map.getZoom()
    container.classList.toggle("map--itinerary-stop-dots", zoom >= 14)
    container.classList.toggle("map--itinerary-stop-names", zoom >= 16)
  }

  itineraryBikeStationMarker(latlng, { name, role, bikes, docks }) {
    const L = window.L
    const labels = this.itineraryLabels()
    const count = role === "pickup" ? bikes : docks
    const countLabel = Number.isFinite(Number(count)) ? String(count) : "•"
    const roleLabel = role === "pickup"
      ? (labels.bike_pickup || "借")
      : (labels.bike_drop || "還")
    return L.marker(latlng, {
      interactive: true,
      keyboard: false,
      zIndexOffset: 580,
      icon: L.divIcon({
        className: `itinerary-bike-station itinerary-bike-station--${role}`,
        html: `<span class="itinerary-bike-station__badge">${this.escapeHtml(roleLabel)}</span><span class="itinerary-bike-station__count">${this.escapeHtml(countLabel)}</span>`,
        iconSize: [ 52, 28 ],
        iconAnchor: [ 26, 14 ]
      })
    }).bindTooltip(name, { direction: "top", opacity: 0.95 })
  }

  itineraryPointLatLng(point) {
    if (point?.lat == null || point?.lon == null) return null
    return [ Number(point.lat), Number(point.lon) ]
  }

  itineraryEndpointMarker(latlng, { kind, name, label }) {
    const L = window.L
    return L.marker(latlng, {
      interactive: true,
      keyboard: false,
      zIndexOffset: kind === "destination" ? 650 : 600,
      icon: L.divIcon({
        className: `itinerary-endpoint itinerary-endpoint--${kind}`,
        html: `<span class="itinerary-endpoint__badge">${label}</span><span class="itinerary-endpoint__name">${this.escapeHtml(name)}</span>`,
        iconSize: [ 120, 28 ],
        iconAnchor: [ 14, 14 ]
      })
    }).bindTooltip(name, { direction: "top", opacity: 0.95 })
  }

  clearItinerary() {
    this.itineraryLayer?.clearLayers()
    this._itineraryPickOriginMarker = null
    this._itineraryPickDestinationMarker = null
  }

  beginItineraryMapPick() {
    if (!this.map || this._onItineraryMapDomClick) return

    // Bottom sheet + backdrop block the map on phones — dismiss so the click lands.
    if (this.element.classList.contains("map-split-layout--layers-open")) {
      this.closeMobileLayers()
    }

    this.map.getContainer().classList.add("map--itinerary-pick")
    // Own the container capture phase so route lines (bubblingMouseEvents=false)
    // and station canvas hits still resolve to a plan point.
    if (this.onStationCanvasClick) {
      this.map.getContainer().removeEventListener("click", this.onStationCanvasClick, true)
    }
    this._onItineraryMapDomClick = (domEvent) => this.handleItineraryMapDomClick(domEvent)
    this.map.getContainer().addEventListener("click", this._onItineraryMapDomClick, true)
  }

  handleItineraryMapDomClick(event) {
    if (!this.itineraryPickField || !this.map) return
    if (event.target?.closest?.(".leaflet-control, .leaflet-popup, .map-float-panel, .map-mobile-toolbar, .map-explore-tools, .map-top-controls")) {
      return
    }

    const latlng = this.map.mouseEventToLatLng(event)
    event.preventDefault()
    event.stopImmediatePropagation()
    this.applyItineraryMapClick(latlng)
  }

  endItineraryMapPick({ silent = false } = {}) {
    const container = this.map?.getContainer?.()
    container?.classList.remove("map--itinerary-pick")
    if (this._onItineraryMapDomClick && container) {
      container.removeEventListener("click", this._onItineraryMapDomClick, true)
      this._onItineraryMapDomClick = null
    }
    if (this._onItineraryMapClick) {
      this.map?.off("click", this._onItineraryMapClick)
      this._onItineraryMapClick = null
    }
    // Restore station canvas hit-testing after pick mode.
    if (this.map && this.onStationCanvasClick) {
      this.map.getContainer().removeEventListener("click", this.onStationCanvasClick, true)
      this.map.getContainer().addEventListener("click", this.onStationCanvasClick, true)
    }
    this.itineraryPickField = null
    this._itineraryPickViaInput = null
    this._itineraryPickInput = null
    if (!silent && this.hasItineraryStatusTarget) this.itineraryStatusTarget.textContent = ""
  }

  applyItineraryMapClick(latlng) {
    if (!latlng) return
    const field = this.itineraryPickField
    const input = this._itineraryPickInput ||
      (field === "via"
        ? this._itineraryPickViaInput
        : (field === "destination" ? this.itineraryDestinationInput() : this.itineraryOriginInput()))
    if (!input) {
      this.endItineraryMapPick()
      return
    }

    input.value = this.itineraryLabels().map_point || ""
    input.dataset.lat = String(latlng.lat)
    input.dataset.lon = String(latlng.lng)
    delete input.dataset.kind
    delete input.dataset.placeId
    delete input.dataset.placeTypes
    this.syncItineraryReady()
    this.endItineraryMapPick()
    this.markItineraryPick(latlng, field)

    // Bring the planner back so the filled field is visible on phones.
    if (this.pageModeFromPath() === "plan") this.openPlanSidebarIfNeeded()
  }

  markItineraryPick(latlng, field) {
    if (!this.map || !window.L || !this.itineraryLayer) return
    const key = field === "via" ? null : (field === "destination" ? "_itineraryPickDestinationMarker" : "_itineraryPickOriginMarker")
    if (key && this[key]) {
      this.itineraryLayer.removeLayer(this[key])
      this[key] = null
    }
    const color = field === "via" ? "#f59e0b" : (field === "destination" ? "#dc2626" : "#2563eb")
    const marker = window.L.circleMarker(latlng, {
      radius: 7,
      color: "#ffffff",
      weight: 2,
      fillColor: color,
      fillOpacity: 1,
      interactive: false
    })
    this.itineraryLayer.addLayer(marker)
    if (key) this[key] = marker
  }

  locateItineraryOrigin() {
    const origin = this.itineraryOriginInput()
    if (!navigator.geolocation || !origin) return
    navigator.geolocation.getCurrentPosition((position) => {
      origin.value = this.itineraryLabels().map_point || ""
      origin.dataset.lat = String(position.coords.latitude)
      origin.dataset.lon = String(position.coords.longitude)
      delete origin.dataset.kind
      delete origin.dataset.placeId
      delete origin.dataset.placeTypes
      this.syncItineraryReady()
      this.markItineraryPick(
        { lat: position.coords.latitude, lng: position.coords.longitude },
        "origin"
      )
    })
  }
}

