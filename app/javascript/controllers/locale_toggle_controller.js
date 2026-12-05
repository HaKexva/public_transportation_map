import { Controller } from "@hotwired/stimulus"

const LOCALE_RELOAD_FLAG = "map-locale-reload"

export default class extends Controller {
  toggle() {
    const current = document.documentElement.dataset.locale || "zh-TW"
    const next = current === "en" ? "zh-TW" : "en"

    // Let the map flush checked layers / camera into sessionStorage before the
    // full reload, so language switches keep the current view.
    window.dispatchEvent(new CustomEvent("map:persist-before-reload"))
    try {
      window.sessionStorage?.setItem(LOCALE_RELOAD_FLAG, "1")
    } catch (_error) {
      // ignore
    }

    document.cookie = `locale=${encodeURIComponent(next)};path=/;max-age=31536000;SameSite=Lax`
    window.location.reload()
  }
}
