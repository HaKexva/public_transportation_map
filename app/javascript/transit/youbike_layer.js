// Public bike station layer (YouBike + Moovo). Collapsed markers: YouBike
// rent mode shows 一般|電動 side by side; Moovo shows one number. The
// sidebar select switches 可借 / 可還; popup keeps the full board.

const MIN_ZOOM = 14
const REFRESH_MS = 120_000
const MOVE_DEBOUNCE_MS = 350
const DISPLAY_STORAGE_KEY = "youbike_marker_display"
const DISPLAY_MODES = [ "rent", "docks" ]
const SINGLE_ICON_SIZE = [ 34, 22 ]
const SPLIT_ICON_SIZE = [ 48, 22 ]

export const YOUBIKE_COLORS = {
  green_light: "#bbf7d0",
  green_dark: "#14532d",
  no_bikes: "#f59e0b",
  no_docks: "#ef4444",
  closed: "#94a3b8",
  // Match 查交通 station board: ordinary / e-bike / docks segments.
  ordinary: "#b45309",
  electric: "#ea580c",
  docks_bar: "#e7e5e4",
  unavailable: "#a8a29e"
}

function mixHex(from, to, t) {
  const parse = (hex) => [
    Number.parseInt(hex.slice(1, 3), 16),
    Number.parseInt(hex.slice(3, 5), 16),
    Number.parseInt(hex.slice(5, 7), 16)
  ]
  const a = parse(from)
  const b = parse(to)
  const amount = Math.min(Math.max(t, 0), 1)
  const channel = (i) => Math.round(a[i] + (b[i] - a[i]) * amount)
  return `#${[ 0, 1, 2 ].map((i) => channel(i).toString(16).padStart(2, "0")).join("")}`
}

export function youbikeGreen(count, capacity = 0) {
  const value = Math.max(Number(count) || 0, 0)
  const cap = Math.max(Number(capacity) || 0, 0)
  const t = cap > 0 ? Math.min(value / cap, 1) : Math.min(value / 10, 1)
  return mixHex(YOUBIKE_COLORS.green_light, YOUBIKE_COLORS.green_dark, t)
}

function escapeHtml(value) {
  return String(value ?? "").replace(/[&<>"']/g, (char) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;"
  }[char]))
}

const LIGHTNING_ICON = `<svg class="youbike-stock__bolt" viewBox="0 0 16 16" aria-hidden="true" focusable="false"><path fill="currentColor" d="M9.2 1.2 3.5 9.1h3.2l-.9 5.7 6.3-8.7H8.8l.4-4.9z"/></svg>`

function stationStock(station) {
  const types = station.bikes_by_type || {}
  const electric = Math.max(Number(types.electric) || 0, 0)
  const yb2 = Math.max(
    Number.isFinite(Number(types.yb2)) ? Number(types.yb2) : (Number(station.bikes) || 0) - electric,
    0
  )
  const docks = Math.max(Number(station.docks) || 0, 0)
  const rent = Math.max(Number(station.bikes) || (yb2 + electric), 0)
  return { yb2, electric, docks, rent }
}

export function metricValue(station, mode = "rent") {
  const stock = stationStock(station)
  switch (mode) {
    case "docks":
      // Moovo geofence return — treat an open station as returnable.
      if (station.dockless) return station.open ? Math.max(Number(station.capacity) || 1, 1) : 0
      return stock.docks
    default: return stock.rent
  }
}

export function countColor(count, capacity = 0, { closed = false, docks = false } = {}) {
  if (closed) return YOUBIKE_COLORS.closed
  const value = Math.max(Number(count) || 0, 0)
  if (value <= 0) return docks ? YOUBIKE_COLORS.no_docks : YOUBIKE_COLORS.no_bikes
  return youbikeGreen(value, capacity)
}

export function youbikeColor(station, mode = "rent") {
  if (!station.open) return YOUBIKE_COLORS.closed
  const value = metricValue(station, mode)
  if (mode === "docks") {
    if (station.dockless) return youbikeGreen(value, station.capacity || value)
    return countColor(value, station.capacity, { docks: true })
  }
  return countColor(value, station.capacity)
}

function readDisplayMode() {
  try {
    const raw = window.localStorage?.getItem(DISPLAY_STORAGE_KEY)
    if (DISPLAY_MODES.includes(raw)) return raw
    // Older builds stored yb2 / electric; collapse those to 可借.
    if (raw === "yb2" || raw === "electric") return "rent"
  } catch (_error) {
    // ignore
  }
  return "rent"
}

export class YoubikeLayer {
  constructor(map, { url, labels = {} }) {
    const L = window.L
    this.map = map
    this.url = url
    this.labels = labels
    this.enabled = false
    this.displayMode = readDisplayMode()
    this.regionIds = null
    this.lastStations = []
    this.lastMeta = {}
    this.group = L.layerGroup()
    this.markerById = new Map()
    this.pendingFocusId = null
    this.controller = null
    this.abortController = null
    this.timer = null
    this.moveTimer = null
    this.requestSeq = 0
    this.statusEl = null
    this.displaySelectEl = null
    this.displayChipEls = []
    this.onMoveEnd = () => this.scheduleRefresh()
  }

  attach() {
    this.map.on("moveend", this.onMoveEnd)
  }

  bindSidebar({ statusEl = null, displaySelect = null, displayChips = [] } = {}) {
    this.statusEl = statusEl
    this.displaySelectEl = displaySelect
    this.displayChipEls = Array.isArray(displayChips) ? displayChips : []
    this.syncSidebar()
  }

  setRegionFilter(regionIds) {
    const next = Array.isArray(regionIds) && regionIds.length > 0 ? regionIds.map(String) : null
    const same = JSON.stringify(this.regionIds || []) === JSON.stringify(next || [])
    this.regionIds = next
    if (this.enabled && !same) this.refresh()
  }

  setDisplayMode(mode) {
    if (!DISPLAY_MODES.includes(mode) || mode === this.displayMode) return
    this.displayMode = mode
    try {
      window.localStorage?.setItem(DISPLAY_STORAGE_KEY, mode)
    } catch (_error) {
      // ignore
    }
    this.syncSidebar()
    if (this.enabled && this.lastStations.length) {
      this.render({ stations: this.lastStations, ...this.lastMeta })
    }
  }

  setEnabled(on) {
    this.enabled = !!on
    if (this.enabled) {
      this.group.addTo(this.map)
      this.startTimer()
      this.refresh()
    } else {
      this.stopTimer()
      this.abort()
      this.group.clearLayers()
      this.markerById.clear()
      this.pendingFocusId = null
      this.group.remove()
      this.setStatus("")
    }
    this.syncSidebar()
  }

  mapIsReady() {
    return Boolean(this.map && this.map._loaded)
  }

  syncSidebar() {
    if (this.displaySelectEl) {
      this.displaySelectEl.disabled = !this.enabled
      this.displaySelectEl.value = this.displayMode
    }
    this.displayChipEls.forEach((chip) => {
      const active = chip.dataset.youbikeDisplay === this.displayMode
      chip.classList.toggle("bike-display-chip--active", active)
      chip.setAttribute("aria-pressed", active ? "true" : "false")
      chip.disabled = !this.enabled
    })
  }

  startTimer() {
    this.stopTimer()
    this.timer = setInterval(() => {
      if (!document.hidden) this.refresh()
    }, REFRESH_MS)
  }

  stopTimer() {
    if (this.timer) clearInterval(this.timer)
    this.timer = null
  }

  scheduleRefresh() {
    if (!this.enabled) return
    if (this.moveTimer) clearTimeout(this.moveTimer)
    this.moveTimer = setTimeout(() => this.refresh(), MOVE_DEBOUNCE_MS)
  }

  abort() {
    if (this.abortController) this.abortController.abort()
    this.abortController = null
  }

  setStatus(text) {
    if (this.statusEl) this.statusEl.textContent = text || ""
  }

  async refresh() {
    if (!this.enabled) return
    if (!this.mapIsReady()) {
      this.scheduleRefresh()
      return
    }

    let zoom
    let bounds
    try {
      zoom = this.map.getZoom()
      bounds = this.map.getBounds()
    } catch (_error) {
      // Leaflet throws if size/view is not ready yet (common during Turbo swaps).
      this.scheduleRefresh()
      return
    }

    if (zoom < MIN_ZOOM) {
      this.abort()
      this.group.clearLayers()
      this.lastStations = []
      this.setStatus(this.labels.zoom_in || "")
      return
    }

    const bbox = [
      bounds.getSouth(), bounds.getWest(), bounds.getNorth(), bounds.getEast()
    ].map((value) => value.toFixed(5)).join(",")

    this.abort()
    const controller = new AbortController()
    this.abortController = controller
    const seq = ++this.requestSeq

    try {
      const params = new URLSearchParams({ bbox })
      if (this.regionIds?.length) params.set("regions", this.regionIds.join(","))
      const response = await fetch(`${this.url}?${params}`, {
        signal: controller.signal,
        headers: { Accept: "application/json" }
      })
      if (!response.ok) throw new Error(`HTTP ${response.status}`)
      const payload = await response.json()
      if (!this.enabled || seq !== this.requestSeq) return
      this.render(payload)
    } catch (error) {
      if (error.name === "AbortError") return
      this.setStatus(this.labels.error || "")
    }
  }

  // Search stations by name across all feeds (no bbox needed).
  async searchStations(query, { signal } = {}) {
    const params = new URLSearchParams({ q: String(query || "").trim() })
    if (this.regionIds?.length) params.set("regions", this.regionIds.join(","))
    const response = await fetch(`${this.url}?${params}`, {
      signal,
      headers: { Accept: "application/json" }
    })
    if (!response.ok) throw new Error(`youbike search ${response.status}`)
    const payload = await response.json()
    return Array.isArray(payload.stations) ? payload.stations : []
  }

  // Fly to a search result; the viewport refresh renders it and opens its popup.
  focusStation(station) {
    if (!station?.lat || !station?.lng) return
    this.pendingFocusId = station.id != null ? String(station.id) : null
    const zoom = Math.max(this.map.getZoom() || 0, 17)
    this.map.flyTo([ station.lat, station.lng ], zoom, { duration: 0.6 })
    // flyTo triggers moveend → refresh, which renders the marker.
    this.scheduleRefresh()
  }

  render(payload) {
    const L = window.L
    this.group.clearLayers()
    this.markerById.clear()
    const stations = Array.isArray(payload.stations) ? payload.stations : []
    this.lastStations = stations
    this.lastMeta = {
      truncated: payload.truncated,
      stale: payload.stale,
      error: payload.error
    }
    const mode = this.displayMode
    stations.forEach((station) => {
      const split = mode === "rent" && !station.dockless
      const size = split ? SPLIT_ICON_SIZE : SINGLE_ICON_SIZE
      const marker = L.marker([ station.lat, station.lng ], {
        icon: L.divIcon({
          className: "youbike-marker-icon",
          html: this.markerHtml(station, mode),
          iconSize: size,
          iconAnchor: [ size[0] / 2, size[1] / 2 ]
        }),
        keyboard: false,
        riseOnHover: true
      })
      marker.bindPopup(() => this.popupHtml(station), { maxWidth: 320 })
      marker.bindTooltip(escapeHtml(station.name), { direction: "top", offset: [ 0, -10 ] })
      if (station.id != null) this.markerById.set(String(station.id), marker)
      this.group.addLayer(marker)
    })
    if (this.pendingFocusId) {
      const pending = this.markerById.get(this.pendingFocusId)
      if (pending) {
        this.pendingFocusId = null
        pending.openPopup()
      }
    }

    const parts = [ this.labels.count ? this.labels.count.replace("%{count}", stations.length) : `${stations.length}` ]
    if (payload.truncated) parts.push(this.labels.truncated || "")
    if (payload.stale) parts.push(this.labels.stale || "")
    if (payload.error) parts.push(this.labels.error || "")
    this.setStatus(parts.filter(Boolean).join(" · "))
  }

  capacityBarHtml(station, stock) {
    const capacity = Math.max(Number(station.capacity) || 0, 0)
    if (!capacity) return ""

    const ordinary = Math.min(stock.yb2, capacity)
    const electric = Math.min(stock.electric, Math.max(capacity - ordinary, 0))
    const docks = Math.min(stock.docks, Math.max(capacity - ordinary - electric, 0))
    const unavailable = Math.max(capacity - ordinary - electric - docks, 0)
    const pct = (value) => `${((value / capacity) * 100).toFixed(2)}%`
    const l = this.labels
    const unavailableLabel = unavailable > 0
      ? `<span>${escapeHtml((l.unavailable || "無法使用 %{count}").replace("%{count}", String(unavailable)))}</span>`
      : "<span></span>"

    return `
      <div class="youbike-stock__bar" aria-hidden="true">
        <span class="youbike-stock__seg youbike-stock__seg--ordinary" style="width:${pct(ordinary)}"></span>
        <span class="youbike-stock__seg youbike-stock__seg--electric" style="width:${pct(electric)}"></span>
        <span class="youbike-stock__seg youbike-stock__seg--docks" style="width:${pct(docks)}"></span>
        <span class="youbike-stock__seg youbike-stock__seg--unavailable" style="width:${pct(unavailable)}"></span>
      </div>
      <div class="youbike-stock__bar-meta">
        ${unavailableLabel}
        <span>${escapeHtml((l.capacity_docks || "共 %{count} 柱").replace("%{count}", String(capacity)))}</span>
      </div>`
  }

  stockBoardHtml(station) {
    const l = this.labels
    const stock = stationStock(station)
    const { yb2, electric, docks, rent: rentCount } = stock
    if (station.dockless) {
      return `
        <div class="youbike-stock youbike-stock--moovo">
          <div class="youbike-stock__cols youbike-stock__cols--moovo">
            <div class="youbike-stock__col">
              <span class="youbike-stock__label">${escapeHtml(l.rent || "可借")}</span>
              <span class="youbike-stock__num">${rentCount}</span>
            </div>
            <div class="youbike-stock__col">
              <span class="youbike-stock__label">${escapeHtml(l.return || "可還")}</span>
              <span class="youbike-stock__num youbike-stock__num--muted">${escapeHtml(l.geofence || "圍籬")}</span>
            </div>
          </div>
        </div>`
    }

    const ordinaryClass = yb2 > 0 ? "youbike-stock__num--ok" : "youbike-stock__num--empty"
    const electricClass = electric > 0 ? "youbike-stock__num--electric" : "youbike-stock__num--empty"
    const docksClass = docks > 0 ? "youbike-stock__num--ok" : "youbike-stock__num--nodock"
    return `
      <div class="youbike-stock">
        <div class="youbike-stock__cols">
          <div class="youbike-stock__col">
            <span class="youbike-stock__label">${escapeHtml(l.ordinary || "可借普通車")}</span>
            <span class="youbike-stock__num ${ordinaryClass}">${yb2}</span>
          </div>
          <div class="youbike-stock__col">
            <span class="youbike-stock__label">${escapeHtml(l.ebike || "可借電輔車")}</span>
            <span class="youbike-stock__num ${electricClass}">${LIGHTNING_ICON}${electric}</span>
          </div>
          <div class="youbike-stock__col">
            <span class="youbike-stock__label">${escapeHtml(l.return || "可還")}</span>
            <span class="youbike-stock__num ${docksClass}">${docks}</span>
          </div>
        </div>
        ${this.capacityBarHtml(station, stock)}
      </div>`
  }

  markerHtml(station, mode = this.displayMode) {
    if (mode === "rent" && !station.dockless) {
      const { yb2, electric } = stationStock(station)
      const left = countColor(yb2, station.capacity, { closed: !station.open })
      const right = !station.open
        ? YOUBIKE_COLORS.closed
        : (electric > 0 ? YOUBIKE_COLORS.electric : YOUBIKE_COLORS.no_bikes)
      return `
        <div class="youbike-marker youbike-marker--split">
          <span class="youbike-marker__half" style="--youbike-color:${escapeHtml(left)}">
            <span class="youbike-marker__value">${yb2}</span>
          </span>
          <span class="youbike-marker__half youbike-marker__half--electric" style="--youbike-color:${escapeHtml(right)}">
            <span class="youbike-marker__value">${LIGHTNING_ICON}${electric}</span>
          </span>
        </div>`
    }

    const color = youbikeColor(station, mode)
    const value = mode === "docks" && station.dockless
      ? escapeHtml(this.labels.geofence || "圍籬")
      : metricValue(station, mode)
    return `
      <div class="youbike-marker youbike-marker--chip" style="--youbike-color:${escapeHtml(color)}">
        <span class="youbike-marker__value">${value}</span>
      </div>`
  }

  popupHtml(station) {
    const l = this.labels
    const address = station.address ? `<div class="youbike-popup__address">${escapeHtml(station.address)}</div>` : ""
    const district = station.district ? ` · ${escapeHtml(station.district)}` : ""
    const status = station.open ? (l.open || "") : (l.closed || "")
    const english = document.documentElement.lang?.startsWith("en")
    const system = english ? (station.system_en || station.system) : (station.system || station.system_en)
    const legacy = station.legacy
      ? `<div class="youbike-popup__meta">${escapeHtml((l.formerly || "原 %{name}").replace("%{name}", station.legacy))}</div>`
      : ""
    return `
      <div class="youbike-popup">
        <div class="youbike-popup__title">${escapeHtml(station.name)}</div>
        <div class="youbike-popup__meta">${escapeHtml(system || "YouBike")}${district}</div>
        ${legacy}
        <div class="youbike-popup__meta">${status}</div>
        ${address}
        ${this.stockBoardHtml(station)}
        <div class="youbike-popup__foot">${escapeHtml(l.updated || "")} ${escapeHtml(station.updated_at || "")}</div>
      </div>`
  }

  destroy() {
    this.stopTimer()
    this.abort()
    if (this.moveTimer) clearTimeout(this.moveTimer)
    this.map.off("moveend", this.onMoveEnd)
    this.group.clearLayers()
    this.group.remove()
    this.statusEl = null
    this.displaySelectEl = null
    this.displayChipEls = []
  }
}
