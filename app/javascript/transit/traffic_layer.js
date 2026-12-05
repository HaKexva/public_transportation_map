// Congestion layer for all of Taiwan. The freeways (國道) load once and are
// drawn on a canvas; the one-minute live feed only recolours them. Every
// other road (快速道路, 省道, 縣道, city streets) is fetched per map box and
// zoom, with its live level, whenever the map moves. Levels: 1 順暢,
// 2–3 車多, 4–5 壅塞, -1 道路封閉.

const REFRESH_MS = 60_000
const ROADS_REFRESH_MS = 120_000
const ROADS_MIN_ZOOM = 8
const ROADS_DEBOUNCE_MS = 350
const STORAGE_KEY = "transit.traffic"
const PANE = "traffic"

export const TRAFFIC_COLORS = {
  smooth: "#16a34a",
  busy: "#f59e0b",
  heavy: "#ef4444",
  jam: "#7f1d1d",
  closed: "#111827",
  unknown: "#94a3b8"
}

export function trafficBand(level) {
  switch (Number(level)) {
    case 1: return "smooth"
    case 2: return "busy"
    case 3: return "busy"
    case 4: return "heavy"
    case 5: return "jam"
    case -1: return "closed"
    default: return "unknown"
  }
}

function escapeHtml(value) {
  return String(value ?? "").replace(/[&<>"']/g, (char) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;"
  }[char]))
}

function format(template, vars = {}) {
  return String(template || "").replace(/%\{(\w+)\}/g, (_match, name) => vars[name] ?? "")
}

export class TrafficLayer {
  constructor(map, { shapesUrl, liveUrl, roadsUrl, labels = {} } = {}) {
    this.map = map
    this.shapesUrl = shapesUrl
    this.liveUrl = liveUrl
    this.roadsUrl = roadsUrl
    this.roadSections = []
    this.roadsGroup = null
    this.roadsNote = null
    this.roadsController = null
    this.roadsTimer = null
    this.roadsMoveHandler = null
    this.labels = labels
    this.enabled = false
    this.sections = []
    this.lines = new Map()
    this.live = {}
    this.timer = null
    this.button = null
    this.controller = null
  }

  static savedEnabled() {
    try {
      return window.localStorage?.getItem(STORAGE_KEY) === "1"
    } catch (_error) {
      return false
    }
  }

  bindButton(button) {
    this.button = button
    this.syncButton()
  }

  async setEnabled(on, { remember = true } = {}) {
    if (on === this.enabled) return
    this.enabled = on
    if (remember) {
      try {
        window.localStorage?.setItem(STORAGE_KEY, on ? "1" : "0")
      } catch (_error) {
        // storage unavailable: the choice just lasts for this page
      }
    }
    this.syncButton()
    if (!on) {
      this.stop()
      return
    }
    this.showLegend(this.labels.loading)
    await this.start()
  }

  toggle() {
    return this.setEnabled(!this.enabled)
  }

  async start() {
    this.controller?.abort()
    this.controller = new AbortController()
    const { signal } = this.controller
    try {
      if (!this.sections.length) await this.loadShapes(signal)
      if (!this.enabled) return
      this.draw()
    } catch (error) {
      if (error.name === "AbortError") return
      this.showLegend(this.labels.unavailable, { error: true })
      return
    }
    if (!this.enabled) return
    // Freeway live and provincial/city roads are independent: one failing
    // must not blank the other.
    try {
      await this.loadLive(signal)
    } catch (error) {
      if (error.name === "AbortError") return
    }
    clearInterval(this.timer)
    this.timer = setInterval(() => {
      if (document.hidden || !this.enabled) return
      this.loadLive().catch(() => {})
    }, REFRESH_MS)
    this.startRoads()
  }

  startRoads() {
    if (!this.roadsUrl) return
    this.roadsMoveHandler ||= () => {
      clearTimeout(this.roadsDebounce)
      this.roadsDebounce = setTimeout(() => this.loadRoads(), ROADS_DEBOUNCE_MS)
    }
    this.map.off("moveend", this.roadsMoveHandler)
    this.map.on("moveend", this.roadsMoveHandler)
    clearInterval(this.roadsTimer)
    this.roadsTimer = setInterval(() => {
      if (!document.hidden && this.enabled) this.loadRoads()
    }, ROADS_REFRESH_MS)
    this.loadRoads()
  }

  stopRoads() {
    clearTimeout(this.roadsDebounce)
    clearInterval(this.roadsTimer)
    this.roadsTimer = null
    this.roadsController?.abort()
    if (this.roadsMoveHandler) this.map?.off("moveend", this.roadsMoveHandler)
    this.clearRoads()
  }

  clearRoads() {
    this.roadsGroup?.remove()
    this.roadsGroup = null
    this.roadSections = []
    this.roadsNote = null
  }

  async loadRoads() {
    if (!this.enabled || !this.roadsUrl) return
    const zoom = Math.round(this.map.getZoom())
    if (zoom < ROADS_MIN_ZOOM) {
      this.clearRoads()
      this.showLegend()
      return
    }
    this.roadsController?.abort()
    this.roadsController = new AbortController()
    const { signal } = this.roadsController
    const bounds = this.map.getBounds().pad(0.15)
    const bbox = [ bounds.getSouth(), bounds.getWest(), bounds.getNorth(), bounds.getEast() ]
      .map((value) => value.toFixed(4)).join(",")
    try {
      const response = await fetch(`${this.roadsUrl}?bbox=${bbox}&zoom=${zoom}`, {
        signal, headers: { Accept: "application/json" }
      })
      if (!response.ok) throw new Error("road traffic unavailable")
      const body = await response.json()
      if (!this.enabled) return
      this.roadSections = Array.isArray(body.sections) ? body.sections : []
      this.roadsNote = !body.imported ? this.labels.roads_missing : (!body.live ? this.labels.roads_paused : null)
      this.drawRoads()
      this.showLegend()
    } catch (error) {
      if (error.name === "AbortError") return
      this.roadsNote = this.labels.roads_error
      this.showLegend()
    }
  }

  drawRoads() {
    const L = window.L
    if (!L || !this.map) return
    this.roadsGroup?.remove()
    this.ensurePane()
    this.renderer ||= L.canvas({ pane: PANE, padding: 0.4 })
    this.roadsGroup = L.layerGroup().addTo(this.map)
    this.roadSections.forEach((section) => {
      if (section.level === null || section.level === undefined) return
      if (!Array.isArray(section.coords) || section.coords.length < 2) return
      const band = trafficBand(section.level)
      const line = L.polyline(section.coords, {
        renderer: this.renderer,
        pane: PANE,
        color: TRAFFIC_COLORS[band],
        weight: band === "smooth" ? 3 : 5,
        opacity: 0.85,
        lineCap: "round",
        lineJoin: "round",
        dashArray: band === "closed" ? "4 6" : null
      })
      line.bindTooltip(() => this.roadTooltip(section, band), { sticky: true, direction: "top", opacity: 0.95 })
      this.roadsGroup.addLayer(line)
    })
  }

  roadTooltip(section, band) {
    const lines = [ `<strong>${escapeHtml(section.name || section.road)}</strong>`, escapeHtml(this.labels[band] || "") ]
    if (section.level !== -1 && section.speed > 0) {
      lines.push(escapeHtml(format(this.labels.speed, { speed: section.speed })))
    }
    return lines.join("<br>")
  }

  stop() {
    this.stopRoads()
    this.controller?.abort()
    clearInterval(this.timer)
    this.timer = null
    this.group?.remove()
    this.group = null
    this.lines.clear()
    this.hideLegend()
  }

  destroy() {
    this.stop()
    this.legendEl?.remove()
    this.legendEl = null
    this.enabled = false
  }

  async loadShapes(signal) {
    const response = await fetch(this.shapesUrl, { signal, headers: { Accept: "application/json" } })
    if (!response.ok) throw new Error("traffic shapes unavailable")
    const body = await response.json()
    this.sections = Array.isArray(body.sections) ? body.sections : []
  }

  async loadLive(signal) {
    const response = await fetch(this.liveUrl, { signal, headers: { Accept: "application/json" } })
    if (!response.ok) throw new Error("traffic live unavailable")
    const body = await response.json()
    this.live = body.sections || {}
    this.updatedAt = body.updated_at
    this.recolor()
    this.showLegend()
  }

  ensurePane() {
    if (this.map.getPane(PANE)) return
    const pane = this.map.createPane(PANE)
    // Above the route lines of the page, below markers and popups.
    pane.style.zIndex = 430
  }

  draw() {
    const L = window.L
    if (!L || !this.map) return
    this.group?.remove()
    this.ensurePane()
    this.renderer ||= L.canvas({ pane: PANE, padding: 0.4 })
    this.group = L.layerGroup().addTo(this.map)
    this.lines.clear()
    this.sections.forEach((section) => {
      if (!Array.isArray(section.coords) || section.coords.length < 2) return
      const line = L.polyline(section.coords, {
        renderer: this.renderer,
        pane: PANE,
        color: TRAFFIC_COLORS.unknown,
        weight: 5,
        opacity: 0.9,
        lineCap: "round",
        lineJoin: "round"
      })
      line.bindTooltip(() => this.tooltipFor(section), { sticky: true, direction: "top", opacity: 0.95 })
      this.group.addLayer(line)
      this.lines.set(section.id, line)
    })
  }

  recolor() {
    this.lines.forEach((line, id) => {
      const live = this.live[id]
      const band = live ? trafficBand(live.level) : "unknown"
      line.setStyle({
        color: TRAFFIC_COLORS[band],
        weight: band === "smooth" ? 4 : 6,
        dashArray: band === "closed" ? "4 6" : null
      })
    })
  }

  tooltipFor(section) {
    const live = this.live[section.id]
    const lines = [ `<strong>${escapeHtml(section.name)}</strong>` ]
    if (live) {
      const band = trafficBand(live.level)
      lines.push(`${escapeHtml(this.labels[band] || "")}`)
      if (live.level !== -1 && live.speed > 0) {
        lines.push(escapeHtml(format(this.labels.speed, { speed: live.speed })))
      }
      if (live.minutes > 0) lines.push(escapeHtml(format(this.labels.minutes, { minutes: live.minutes })))
    }
    return lines.join("<br>")
  }

  syncButton() {
    if (!this.button) return
    this.button.classList.toggle("is-active", this.enabled)
    this.button.setAttribute("aria-pressed", this.enabled ? "true" : "false")
  }

  legend() {
    if (this.legendEl) return this.legendEl
    const el = document.createElement("div")
    el.className = "traffic-legend"
    el.hidden = true
    this.map.getContainer().appendChild(el)
    // Reading the legend must not pan or zoom the map.
    window.L?.DomEvent?.disableClickPropagation(el)
    this.legendEl = el
    return el
  }

  showLegend(message, { error = false } = {}) {
    const el = this.legend()
    el.hidden = false
    el.classList.toggle("traffic-legend--error", error)
    if (message) {
      el.innerHTML = `<p class="traffic-legend__title">${escapeHtml(this.labels.title)}</p><p class="traffic-legend__note">${escapeHtml(message)}</p>`
      return
    }
    const swatches = [ "smooth", "busy", "heavy", "jam", "closed" ].map((band) => (
      `<li><span class="traffic-legend__swatch" style="background:${TRAFFIC_COLORS[band]}"></span>${escapeHtml(this.labels[band])}</li>`
    )).join("")
    const time = this.updatedAt ? new Date(this.updatedAt) : null
    const clock = time && !Number.isNaN(time.getTime())
      ? time.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })
      : ""
    const zoomHint = this.map.getZoom() < ROADS_MIN_ZOOM ? this.labels.zoom_hint : ""
    const notes = [ clock ? format(this.labels.updated, { time: clock }) : "", this.labels.source, this.roadsNote, zoomHint ]
      .filter(Boolean).map(escapeHtml).join(" ")
    el.innerHTML = `<p class="traffic-legend__title">${escapeHtml(this.labels.title)}</p>` +
      `<ul class="traffic-legend__list">${swatches}</ul>` +
      `<p class="traffic-legend__note">${notes}</p>`
  }

  hideLegend() {
    if (this.legendEl) this.legendEl.hidden = true
  }
}
