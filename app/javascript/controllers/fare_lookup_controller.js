import { Controller } from "@hotwired/stimulus"

// 票價查詢 for one transport mode: a chain of searchable dropdowns (system /
// city / route / … / origin / destination). Each one opens as a list and
// narrows as you type a name or code. Picking a step loads the next one's
// choices from the server; once the last is picked the fare is fetched.
export default class extends Controller {
  static targets = [ "field", "input", "list", "status", "result" ]
  static values = { mode: String, steps: Array, choicesUrl: String, quoteUrl: String, labels: Object }

  static MAX_ROWS = 80

  connect() {
    this.requestId = 0
    this.options = {}
    this.values = {}
    this.active = {}
    this.onDocumentClick = (event) => {
      if (!this.element.contains(event.target) || !event.target.closest(".fare-combo")) this.closeAll()
    }
    document.addEventListener("click", this.onDocumentClick)
    this.loadStep(0)
  }

  disconnect() {
    document.removeEventListener("click", this.onDocumentClick)
  }

  prevent(event) {
    event.preventDefault()
  }

  t(key, vars = {}) {
    const value = String(key).split(".").reduce((node, part) => node?.[part], this.labelsValue)
    if (typeof value !== "string") return key
    return value.replace(/%\{(\w+)\}/g, (_, name) => (vars[name] ?? ""))
  }

  // ---- step plumbing ---------------------------------------------------------
  stepOf(node) {
    return node.closest("[data-step]").dataset.step
  }

  indexOf(step) {
    return this.stepsValue.indexOf(step)
  }

  inputFor(step) {
    return this.inputTargets.find((node) => this.stepOf(node) === step)
  }

  listFor(step) {
    return this.listTargets.find((node) => this.stepOf(node) === step)
  }

  selections(upTo) {
    const picked = {}
    this.stepsValue.slice(0, upTo).forEach((step) => {
      picked[step] = this.values[step] || ""
    })
    return picked
  }

  clearFrom(index) {
    this.requestId += 1
    for (let i = index; i < this.stepsValue.length; i += 1) {
      const step = this.stepsValue[i]
      const input = this.inputFor(step)
      input.value = ""
      input.disabled = true
      this.options[step] = []
      this.values[step] = ""
      this.closeList(step)
    }
  }

  // ---- search ----------------------------------------------------------------
  normalize(text) {
    return String(text ?? "").normalize("NFKC").replace(/臺/g, "台").toLowerCase().replace(/\s+/g, "")
  }

  matches(step, query) {
    const needle = this.normalize(query)
    const rows = this.options[step] || []
    if (!needle) return rows
    const scored = []
    rows.forEach((row, order) => {
      const haystack = row.norm
      if (!haystack.includes(needle)) return
      const exact = row.keys.includes(needle) ? 0 : (row.keys.some((key) => key.startsWith(needle)) ? 1 : 2)
      scored.push([ exact, order, row ])
    })
    return scored.sort((a, b) => a[0] - b[0] || a[1] - b[1]).map((entry) => entry[2])
  }

  open(event) {
    const step = this.stepOf(event.currentTarget)
    const input = event.currentTarget
    if (input.disabled) return
    // Showing the picked item: list everything, not just itself.
    const showAll = this.values[step] && input.value === this.labelOf(step)
    this.renderList(step, showAll ? "" : input.value)
  }

  labelOf(step) {
    return (this.options[step] || []).find((row) => row.value === this.values[step])?.label
  }

  async filter(event) {
    const input = event.currentTarget
    const step = this.stepOf(input)
    // Typing over a picked value un-picks it (and everything after it).
    if (this.values[step] && input.value !== this.labelOf(step)) {
      this.values[step] = ""
      this.clearFrom(this.indexOf(step) + 1)
      this.resultTarget.replaceChildren()
    }
    this.renderList(step, input.value)
  }

  renderList(step, query) {
    const list = this.listFor(step)
    const input = this.inputFor(step)
    const rows = this.matches(step, query)
    list.replaceChildren()
    this.active[step] = rows.length ? 0 : -1
    rows.slice(0, this.constructor.MAX_ROWS).forEach((row, index) => {
      const item = document.createElement("li")
      item.className = "fare-combo__item"
      item.setAttribute("role", "option")
      item.id = `fare-opt-${step}-${index}`
      item.textContent = row.label
      item.dataset.value = row.value
      if (index === 0) item.classList.add("is-active")
      if (row.value === this.values[step]) item.setAttribute("aria-selected", "true")
      item.addEventListener("mousedown", (event) => {
        event.preventDefault()
        this.pick(step, row)
      })
      list.appendChild(item)
    })
    if (!rows.length) {
      const empty = document.createElement("li")
      empty.className = "fare-combo__empty"
      empty.textContent = this.t("no_match")
      list.appendChild(empty)
    } else if (rows.length > this.constructor.MAX_ROWS) {
      const more = document.createElement("li")
      more.className = "fare-combo__empty"
      more.textContent = this.t("more_results")
      list.appendChild(more)
    }
    list.hidden = false
    input.setAttribute("aria-expanded", "true")
    this.shown = this.shown || {}
    this.shown[step] = rows
  }

  closeList(step) {
    const list = this.listFor(step)
    if (list) list.hidden = true
    this.inputFor(step)?.setAttribute("aria-expanded", "false")
  }

  closeAll() {
    this.stepsValue.forEach((step) => this.closeList(step))
  }

  key(event) {
    const input = event.currentTarget
    const step = this.stepOf(input)
    const list = this.listFor(step)
    const items = [ ...list.querySelectorAll(".fare-combo__item") ]
    if (event.key === "Escape") {
      this.closeList(step)
      return
    }
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault()
      if (list.hidden) this.open(event)
      if (!items.length) return
      const delta = event.key === "ArrowDown" ? 1 : -1
      const next = (Math.max(this.active[step], 0) + delta + items.length) % items.length
      this.setActive(step, items, next)
      return
    }
    if (event.key === "Enter") {
      event.preventDefault()
      const rows = this.shown?.[step] || []
      const row = rows[Math.max(this.active[step], 0)]
      if (!list.hidden && row) this.pick(step, row)
    }
  }

  setActive(step, items, index) {
    items.forEach((item, i) => item.classList.toggle("is-active", i === index))
    this.active[step] = index
    items[index]?.scrollIntoView({ block: "nearest" })
    this.inputFor(step).setAttribute("aria-activedescendant", items[index]?.id || "")
  }

  // ---- choosing and loading --------------------------------------------------
  async pick(step, row) {
    const index = this.indexOf(step)
    const input = this.inputFor(step)
    input.value = row.label
    this.values[step] = row.value
    this.closeList(step)
    this.clearFrom(index + 1)
    this.resultTarget.replaceChildren()
    this.statusTarget.textContent = ""
    if (index + 1 < this.stepsValue.length) {
      await this.loadStep(index + 1)
    } else {
      await this.quote()
    }
  }

  async loadStep(index) {
    const step = this.stepsValue[index]
    const input = this.inputFor(step)
    const id = this.requestId
    const params = new URLSearchParams({ mode: this.modeValue, step, ...this.selections(index) })
    input.disabled = true
    this.statusTarget.textContent = this.t("loading")
    try {
      const response = await fetch(`${this.choicesUrlValue}?${params}`, { headers: { Accept: "application/json" } })
      if (!response.ok) throw new Error(String(response.status))
      const { choices } = await response.json()
      if (id !== this.requestId) return
      this.options[step] = choices.map((row) => {
        const search = [ row.label, row.value, row.search ].filter(Boolean).join(" ")
        return {
          ...row,
          norm: this.normalize(search),
          keys: [ row.label, row.value, ...(row.search || "").split(/\s+/) ].map((text) => this.normalize(text)).filter(Boolean)
        }
      })
      input.disabled = choices.length === 0
      this.statusTarget.textContent = choices.length ? "" : this.t("no_choices")
      const preset = this.options[step].find((row) => row.default)
      if (preset) await this.pick(step, preset)
    } catch (_error) {
      if (id === this.requestId) this.statusTarget.textContent = this.t("failed")
    }
  }

  async quote() {
    const id = this.requestId
    const params = new URLSearchParams({ mode: this.modeValue, ...this.selections(this.stepsValue.length) })
    this.statusTarget.textContent = this.t("loading")
    try {
      const response = await fetch(`${this.quoteUrlValue}?${params}`, { headers: { Accept: "application/json" } })
      if (!response.ok) throw new Error(String(response.status))
      const quote = await response.json()
      if (id !== this.requestId) return
      this.statusTarget.textContent = ""
      this.render(quote)
    } catch (_error) {
      if (id === this.requestId) this.statusTarget.textContent = this.t("failed")
    }
  }

  money(row) {
    return row.max !== row.min
      ? this.t("money_range", { min: row.min, max: row.max })
      : (row.max === 0 ? this.t("free") : this.t("money", { amount: row.min }))
  }

  render(quote) {
    const card = document.createElement("section")
    card.className = "fare-quote"

    const heading = document.createElement("h2")
    heading.className = "fare-quote__route"
    heading.textContent = `${quote.origin} → ${quote.destination}`
    card.appendChild(heading)

    if (quote.operator) card.appendChild(this.paragraph("fare-quote__meta", quote.operator))
    if (quote.distance_km) card.appendChild(this.paragraph("fare-quote__meta", this.t("distance", { km: quote.distance_km })))

    if (quote.unavailable) {
      card.appendChild(this.paragraph("fare-quote__unavailable", this.t(`unavailable.${quote.unavailable}`)))
    }
    ;(quote.groups || []).forEach((group) => card.appendChild(this.renderGroup(group)))
    ;(quote.notes || []).forEach((note) => card.appendChild(this.paragraph("fare-quote__note", note)))
    this.resultTarget.replaceChildren(card)
  }

  renderGroup(group) {
    const block = document.createElement("div")
    block.className = "fare-quote__group"
    if (group.title) block.appendChild(this.paragraph("fare-quote__title", group.title))
    if (group.unavailable) {
      block.appendChild(this.paragraph("fare-quote__unavailable", this.t(`unavailable.${group.unavailable}`)))
      if (group.url) {
        const link = document.createElement("a")
        link.className = "fare-quote__link"
        link.href = group.url
        link.target = "_blank"
        link.rel = "noopener"
        link.textContent = this.t("official_site")
        block.appendChild(link)
      }
    }
    if ((group.rows || []).length) {
      const list = document.createElement("dl")
      list.className = "fare-quote__rows"
      group.rows.forEach((row) => {
        const line = document.createElement("div")
        line.className = "fare-quote__row"
        const label = document.createElement("dt")
        label.textContent = this.t(`passenger.${row.passenger}`)
        const value = document.createElement("dd")
        value.textContent = this.money(row)
        line.append(label, value)
        list.appendChild(line)
      })
      block.appendChild(list)
    }
    if (group.note) block.appendChild(this.paragraph("fare-quote__note", group.note))
    return block
  }

  paragraph(className, text) {
    const node = document.createElement("p")
    node.className = className
    node.textContent = text
    return node
  }
}
