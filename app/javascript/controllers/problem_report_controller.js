import { Controller } from "@hotwired/stimulus"

// Form inside the report-problem dialog: prefills the selected route and POSTs.
export default class extends Controller {
  static targets = ["routeLabel", "routeId", "body", "category", "status", "submit", "drawButton", "drawClear", "drawStatus"]
  static values = {
    url: String,
    success: String,
    error: String,
    drawNone: String,
    drawCount: String,
    drawAgain: String,
    drawFirst: String
  }

  connect() {
    this.strokes = []
    this.prefillFromMap()
    this.renderDrawState()
  }

  disconnect() {
    this.mapController()?.stopRouteDrawing?.({ cancel: true })
  }

  mapController() {
    const mapRoot = document.querySelector("[data-controller~='map']")
    return mapRoot ? this.application.getControllerForElementAndIdentifier(mapRoot, "map") : null
  }

  // Hide the dialog (keeping what was typed), let the user pan the map and
  // draw with a pen, then bring the dialog back with the strokes attached.
  startDraw(event) {
    event?.preventDefault()
    const mapCtrl = this.mapController()
    if (!mapCtrl?.startRouteDrawing) return

    const wrapper = this.element.closest("[data-controller~='ruby-ui--dialog']")
    const restore = () => {
      if (wrapper) wrapper.style.display = ""
    }
    if (wrapper) wrapper.style.display = "none"

    mapCtrl.startRouteDrawing({
      strokes: this.strokes,
      onDone: (strokes) => {
        this.strokes = strokes
        this.renderDrawState()
        restore()
      },
      onCancel: restore
    })
  }

  clearDraw(event) {
    event?.preventDefault()
    this.strokes = []
    this.renderDrawState()
  }

  drawnPathJson() {
    const strokes = (this.strokes || []).filter((stroke) => stroke.length >= 2)
    if (strokes.length === 0) return ""
    const geometry = strokes.length === 1
      ? { type: "LineString", coordinates: strokes[0] }
      : { type: "MultiLineString", coordinates: strokes }
    return JSON.stringify(geometry)
  }

  renderDrawState() {
    const strokes = (this.strokes || []).filter((stroke) => stroke.length >= 2)
    const points = strokes.reduce((sum, stroke) => sum + stroke.length, 0)
    if (this.hasDrawStatusTarget) {
      this.drawStatusTarget.textContent = strokes.length === 0
        ? (this.drawNoneValue || "")
        : (this.drawCountValue || "%{strokes} / %{points}")
            .replace("%{strokes}", strokes.length)
            .replace("%{points}", points)
    }
    if (this.hasDrawClearTarget) this.drawClearTarget.hidden = strokes.length === 0
    if (this.hasDrawButtonTarget) {
      const label = strokes.length === 0 ? this.drawFirstValue : this.drawAgainValue
      if (label) this.drawButtonTarget.textContent = label
    }
  }

  open() {
    this.prefillFromMap()
    this.clearStatus()
  }

  prefillFromMap() {
    const mapRoot = document.querySelector("[data-controller~='map']")
    if (!mapRoot) return

    const mapCtrl = this.application.getControllerForElementAndIdentifier(mapRoot, "map")
    const routeId = mapCtrl?.selectedRouteId || mapCtrl?.initialRouteIdValue || ""
    const route = routeId && mapCtrl?.findRoute?.(routeId)

    if (this.hasRouteIdTarget) this.routeIdTarget.value = routeId || ""
    if (this.hasRouteLabelTarget) {
      if (route) {
        const ref = route.ref || route.name || routeId
        const name = route.name && route.name !== ref ? ` ${route.name}` : ""
        this.routeLabelTarget.value = `${ref}${name}`.trim()
      } else if (!this.routeLabelTarget.value) {
        this.routeLabelTarget.value = ""
      }
    }
  }

  async submit(event) {
    event.preventDefault()
    this.clearStatus()

    const body = this.hasBodyTarget ? this.bodyTarget.value.trim() : ""
    if (!body) {
      this.showStatus(this.errorValue || "Please describe the problem.", true)
      return
    }

    const token = document.querySelector("meta[name='csrf-token']")?.content
    const payload = {
      problem_report: {
        body,
        category: this.hasCategoryTarget ? this.categoryTarget.value : "",
        route_label: this.hasRouteLabelTarget ? this.routeLabelTarget.value.trim() : "",
        route_id: this.hasRouteIdTarget ? this.routeIdTarget.value.trim() : "",
        page_url: window.location.href,
        locale: document.documentElement.lang || "",
        drawn_path: this.drawnPathJson()
      }
    }

    if (this.hasSubmitTarget) this.submitTarget.disabled = true

    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          ...(token ? { "X-CSRF-Token": token } : {})
        },
        body: JSON.stringify(payload)
      })

      const data = await response.json().catch(() => ({}))
      if (!response.ok) {
        const message = Array.isArray(data.errors) ? data.errors.join(" ") : (this.errorValue || "Failed to send.")
        this.showStatus(message, true)
        return
      }

      if (this.hasBodyTarget) this.bodyTarget.value = ""
      this.strokes = []
      this.renderDrawState()
      this.showStatus(this.successValue || "Thanks — report received.", false)
    } catch (_error) {
      this.showStatus(this.errorValue || "Failed to send.", true)
    } finally {
      if (this.hasSubmitTarget) this.submitTarget.disabled = false
    }
  }

  clearStatus() {
    if (!this.hasStatusTarget) return
    this.statusTarget.hidden = true
    this.statusTarget.innerHTML = ""
    this.statusTarget.classList.remove("text-destructive", "text-foreground")
  }

  showStatus(html, isError) {
    if (!this.hasStatusTarget) return
    this.statusTarget.hidden = false
    this.statusTarget.innerHTML = html
    this.statusTarget.classList.toggle("text-destructive", isError)
    this.statusTarget.classList.toggle("text-foreground", !isError)
  }
}
