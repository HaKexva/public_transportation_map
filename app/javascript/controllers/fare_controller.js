import { Controller } from "@hotwired/stimulus"

// 票價查詢 page: plan origin → destination, then show per-leg fares for the
// chosen passenger type / payment, including transfer discounts. The API
// returns every passenger type and payment up front, so switching them only
// re-renders.
export default class extends Controller {
  static targets = [
    "origin", "destination", "originResults", "destinationResults",
    "depart", "mode", "passenger", "payment", "submit", "status", "results"
  ]
  static values = { labels: Object, url: String, placesUrl: String }

  connect() {
    this.itineraries = []
    this.picked = { origin: null, destination: null }
    this.timers = {}
    this.aborts = {}
    this.onDocumentClick = (event) => {
      if (!this.element.contains(event.target)) this.closeSuggestions()
    }
    document.addEventListener("click", this.onDocumentClick)
    this.syncReady()
  }

  disconnect() {
    document.removeEventListener("click", this.onDocumentClick)
    Object.values(this.timers).forEach(clearTimeout)
    Object.values(this.aborts).forEach((abort) => abort?.abort())
  }

  t(key, vars = {}) {
    const value = String(key).split(".").reduce((node, part) => node?.[part], this.labelsValue)
    if (typeof value !== "string") return key
    return value.replace(/%\{(\w+)\}/g, (_, name) => (vars[name] ?? ""))
  }

  // ---- preferred transport modes ------------------------------------------
  modeTargetConnected(input) {
    const saved = this.savedModes()
    if (saved) input.checked = saved.includes(input.value)
  }

  selectedModes() {
    return this.modeTargets.filter((input) => input.checked).map((input) => input.value)
  }

  savedModes() {
    try {
      const saved = JSON.parse(localStorage.getItem("transit.modes") || "null")
      return Array.isArray(saved) && saved.length ? saved : null
    } catch (_error) {
      return null
    }
  }

  // At least one mode stays on; the choice is remembered across pages.
  changeMode(event) {
    if (!this.selectedModes().length) event.currentTarget.checked = true
    try {
      localStorage.setItem("transit.modes", JSON.stringify(this.selectedModes()))
    } catch (_error) {
      // storage unavailable: choice just lasts for this page
    }
  }

  // ---- place suggestions -------------------------------------------------
  searchPlaces(event) {
    const input = event.currentTarget
    const field = input.dataset.fareField
    this.picked[field] = null
    this.syncReady()
    clearTimeout(this.timers[field])
    this.aborts[field]?.abort()
    const query = input.value.trim()
    if ([ ...query ].length < 2) {
      this.renderSuggestions(field, [])
      return
    }
    // Open the dropdown right away; results replace the status row when they land.
    this.renderStatus(field, this.t("searching"))
    this.timers[field] = setTimeout(() => this.fetchPlaces(field, query), 120)
  }

  // Fast local lookup opens the dropdown; the slower landmark lookup is
  // added at the top when it answers.
  async fetchPlaces(field, query) {
    this.aborts[field]?.abort()
    const abort = new AbortController()
    this.aborts[field] = abort
    const state = { local: [], landmarks: [], localDone: false, landmarksDone: false }
    const stale = () => abort.signal.aborted || this[`${field}Target`].value.trim() !== query || this.picked[field]
    const load = async (scope, key) => {
      try {
        const response = await fetch(`${this.placesUrlValue}?q=${encodeURIComponent(query)}&scope=${scope}`, {
          headers: { Accept: "application/json" },
          signal: abort.signal
        })
        if (stale()) return
        const body = response.ok ? await response.json() : {}
        if (stale()) return
        state[key] = Array.isArray(body.places) ? body.places : []
      } catch (error) {
        if (error?.name === "AbortError") return
        state[key] = []
      }
      state[`${key}Done`] = true
      this.renderProgress(field, state)
    }
    await Promise.all([ load("local", "local"), load("landmarks", "landmarks") ])
  }

  renderProgress(field, state) {
    if (this.picked[field]) return
    const places = [ ...state.landmarks, ...state.local ]
    if (!places.length) {
      if (state.localDone && state.landmarksDone) this.renderStatus(field, this.t("no_places"))
      return
    }
    this.renderSuggestions(field, places)
    if (!state.landmarksDone) {
      const item = document.createElement("li")
      item.className = "fare-suggestions__status"
      item.textContent = this.t("searching_landmarks")
      this[`${field}ResultsTarget`].append(item)
    }
  }

  renderStatus(field, text) {
    const list = this[`${field}ResultsTarget`]
    const item = document.createElement("li")
    item.className = "fare-suggestions__status"
    item.textContent = text
    list.replaceChildren(item)
    list.classList.remove("hidden")
  }

  renderSuggestions(field, places) {
    const list = this[`${field}ResultsTarget`]
    list.replaceChildren()
    if (!places.length) {
      list.classList.add("hidden")
      return
    }
    places.forEach((place) => {
      const item = document.createElement("li")
      const button = document.createElement("button")
      button.type = "button"
      button.className = "fare-suggestions__item"
      const name = document.createElement("span")
      name.className = "fare-suggestions__name"
      name.textContent = place.label || place.name || ""
      button.append(name)
      if (place.detail) {
        const detail = document.createElement("span")
        detail.className = "fare-suggestions__detail"
        detail.textContent = place.detail
        button.append(detail)
      }
      button.addEventListener("click", () => this.pickPlace(field, place))
      item.append(button)
      list.append(item)
    })
    list.classList.remove("hidden")
  }

  pickPlace(field, place) {
    clearTimeout(this.timers[field])
    this.aborts[field]?.abort()
    this.picked[field] = {
      lat: place.lat, lon: place.lon, name: place.label || place.name,
      ...(place.place_id ? { place_id: place.place_id } : {}),
      ...(Array.isArray(place.types) && place.types.length ? { types: place.types } : {})
    }
    this[`${field}Target`].value = place.label || place.name || ""
    this.closeSuggestions()
    this.syncReady()
  }

  // Both ends must be picked from the dropdown before the form can be sent.
  ready() {
    return Boolean(this.picked.origin && this.picked.destination)
  }

  syncReady() {
    const ready = this.ready()
    this.submitTarget.disabled = !ready
    this.submitTarget.setAttribute("aria-disabled", String(!ready))
    let pending = false
    ;[ "origin", "destination" ].forEach((field) => {
      const input = this[`${field}Target`]
      const unselected = input.value.trim().length > 0 && !this.picked[field]
      input.classList.toggle("fare-input--unselected", unselected)
      input.setAttribute("aria-invalid", String(unselected))
      pending ||= unselected
    })
    const hint = this.t("pick_from_list")
    if (pending && !this.itineraries.length) this.showStatus(hint, false)
    else if (this.statusTarget.textContent === hint) this.showStatus("", false)
  }

  closeSuggestions() {
    ;[ "origin", "destination" ].forEach((field) => {
      const list = this[`${field}ResultsTarget`]
      list.classList.add("hidden")
      list.replaceChildren()
    })
  }

  placeParam(field) {
    return this.picked[field]
  }

  // ---- query -------------------------------------------------------------
  async submit(event) {
    event.preventDefault()
    this.closeSuggestions()
    if (!this.ready()) {
      this.showStatus(this.t("pick_from_list"), true)
      ;(this.picked.origin ? this.destinationTarget : this.originTarget).focus()
      return
    }
    const origin = this.placeParam("origin")
    const destination = this.placeParam("destination")

    this.showStatus(this.t("working"), false)
    this.submitTarget.disabled = true
    this.resultsTarget.replaceChildren()
    try {
      const token = document.querySelector("meta[name='csrf-token']")?.content
      const response = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          ...(token ? { "X-CSRF-Token": token } : {})
        },
        body: JSON.stringify({ origin, destination, depart_at: this.departTarget.value, modes: this.selectedModes() })
      })
      const body = await response.json().catch(() => ({}))
      if (response.status === 422 && body.error === "place_not_found") {
        this.showStatus(this.t("place_not_found"), true)
        return
      }
      if (!response.ok) throw new Error(`fare ${response.status}`)
      this.itineraries = Array.isArray(body.itineraries) ? body.itineraries : []
      this.showStatus(this.itineraries.length ? (body.notice || "") : this.t("empty"), false)
      this.render()
    } catch (_error) {
      this.showStatus(this.t("failed"), true)
    } finally {
      this.syncReady()
    }
  }

  showStatus(text, isError) {
    this.statusTarget.textContent = text
    this.statusTarget.classList.toggle("text-destructive", isError)
    this.statusTarget.classList.toggle("text-muted-foreground", !isError)
  }

  // ---- rendering ---------------------------------------------------------
  selected(targets, fallback) {
    return targets.find((input) => input.checked)?.value || fallback
  }

  render() {
    const passenger = this.selected(this.passengerTargets, "adult")
    const payment = this.selected(this.paymentTargets, "card")
    this.resultsTarget.replaceChildren(
      ...this.itineraries.map((itinerary) => this.renderItinerary(itinerary, passenger, payment))
    )
  }

  renderItinerary(itinerary, passenger, payment) {
    const breakdown = itinerary.fare_breakdown?.[passenger] || {}
    const variant = breakdown[payment] || {}
    const card = document.createElement("li")
    card.className = "fare-card"

    const head = document.createElement("div")
    head.className = "fare-card__head"
    const summary = document.createElement("div")
    const times = document.createElement("p")
    times.className = "fare-card__times"
    times.textContent = this.t("depart_arrive", {
      depart: this.clock(itinerary.depart_at), arrive: this.clock(itinerary.arrive_at)
    })
    const meta = document.createElement("p")
    meta.className = "fare-card__meta"
    const transfers = itinerary.transfers > 0
      ? this.t("transfers", { count: itinerary.transfers })
      : this.t("no_transfer")
    meta.textContent = `${this.t("duration", { minutes: itinerary.duration_minutes })} · ${transfers}`
    summary.append(times, meta)

    const total = document.createElement("div")
    total.className = "fare-card__total"
    const totalLabel = document.createElement("span")
    totalLabel.className = "fare-card__total-label"
    totalLabel.textContent = this.t("total")
    const totalValue = document.createElement("strong")
    totalValue.textContent = variant.total ? this.rangeText(variant.total.min, variant.total.max) : "—"
    total.append(totalLabel, totalValue)
    head.append(summary, total)
    card.append(head)

    if (!variant.total) {
      const note = document.createElement("p")
      note.className = "fare-card__note"
      note.textContent = this.t("unknown_total")
      card.append(note)
    }

    card.append(this.renderLegs(itinerary, variant))
    this.renderTransfers(card, variant)
    this.renderHints(card, breakdown, variant, payment, passenger)
    return card
  }

  renderLegs(itinerary, variant) {
    const rows = new Map((variant.legs || []).map((row) => [ row.leg, row ]))
    const list = document.createElement("ol")
    list.className = "fare-legs"
    ;(itinerary.legs || []).forEach((leg, index) => {
      const item = document.createElement("li")
      item.className = "fare-legs__item"
      const label = document.createElement("span")
      label.className = "fare-legs__label"
      const route = leg.kind === "walk" ? this.t("walk") : (leg.line_name || leg.name || "")
      const ends = leg.kind === "walk" ? "" : ` ${leg.from || ""} → ${leg.to || ""}`
      label.textContent = `${index + 1}. ${route}${ends}`.trim()
      const value = document.createElement("span")
      value.className = "fare-legs__fare"
      value.textContent = leg.kind === "walk" ? this.t("free") : this.legFareText(rows.get(index))
      item.append(label, value)
      list.append(item)
    })
    return list
  }

  legFareText(row) {
    if (!row || !row.available) return this.t("unknown")
    if (row.max === 0) return this.t("free")
    return this.rangeText(row.min, row.max)
  }

  renderTransfers(card, variant) {
    ;(variant.transfers || []).forEach((transfer) => {
      const line = document.createElement("p")
      line.className = "fare-card__discount"
      const from = transfer.from_leg + 1
      const to = transfer.to_leg + 1
      if (transfer.pending) {
        line.textContent = this.t("transfer_pending", { amount: transfer.amount_max, to })
      } else if (transfer.amount_min === transfer.amount_max) {
        line.textContent = this.t("transfer_discount", { amount: transfer.amount_max, from, to })
      } else {
        line.textContent = this.t("transfer_discount_range", {
          min: transfer.amount_min, max: transfer.amount_max, from, to
        })
      }
      card.append(line)
    })
  }

  renderHints(card, breakdown, variant, payment, passenger) {
    ;(variant.missing || []).forEach((missing) => {
      const line = document.createElement("p")
      line.className = "fare-card__note"
      const key = missing.reason === "class_unavailable" ? "missing_class_unavailable" : "missing_no_data"
      line.textContent = this.t(key, {
        leg: missing.leg + 1,
        name: missing.name || "",
        passenger: this.t(`passenger.${passenger}`)
      })
      card.append(line)
    })

    if (payment === "cash") {
      const withCard = breakdown.card?.transfers || []
      const best = Math.max(0, ...withCard.map((transfer) => transfer.amount_max || 0))
      if (best > 0) {
        const hint = document.createElement("p")
        hint.className = "fare-card__hint"
        hint.textContent = this.t("card_hint", { amount: best })
        card.append(hint)
      }
    }
  }

  rangeText(min, max) {
    return min === max
      ? this.t("money", { amount: min })
      : this.t("money_range", { min, max })
  }

  clock(iso) {
    const date = new Date(iso)
    if (Number.isNaN(date.getTime())) return ""
    return date.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", hour12: false })
  }
}
