import { Controller } from "@hotwired/stimulus"

// "Since last shot" for a paced plan block (ShotClockComponent): counts up from
// the shot's age as the server saw it, so the two clocks need not agree. Grey
// before the window, green in it, amber past it; a tone through the announcer
// (announcer:tone - played only while Sound is on) as the window opens and a
// lower one as it closes. A clock that starts past either point (the panel was
// redrawn) stays quiet for it.
const STATES = {
  early: [ "border-gray-300", "text-gray-600", "dark:border-gray-700", "dark:text-gray-300" ],
  window: [ "border-green-600", "bg-green-50", "text-green-800", "dark:border-green-500", "dark:bg-green-950", "dark:text-green-200" ],
  late: [ "border-amber-500", "bg-amber-50", "text-amber-800", "dark:border-amber-500", "dark:bg-amber-950", "dark:text-amber-200" ]
}

export default class extends Controller {
  static targets = [ "time" ]
  static values = { ageMs: Number, from: Number, to: Number }

  connect() {
    this.started = performance.now() - this.ageMsValue
    // the tones already due before this clock started (a redrawn panel): not again
    this.toned = { window: this.ageMsValue >= this.fromValue * 1000, late: this.ageMsValue >= this.toValue * 1000 }
    this.state = null
    this.tick()
    this.timer = setInterval(() => this.tick(), 250)
  }

  disconnect() {
    clearInterval(this.timer)
  }

  tick() {
    const seconds = Math.floor((performance.now() - this.started) / 1000)
    this.timeTarget.textContent = `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`
    const state = seconds < this.fromValue ? "early" : seconds < this.toValue ? "window" : "late"
    if (state === this.state) return

    if (state in this.toned && !this.toned[state]) {
      this.toned[state] = true
      const kind = state === "window" ? "rhythm" : "rhythm_late"
      window.dispatchEvent(new CustomEvent("announcer:tone", { detail: { kind } }))
    }
    Object.values(STATES).forEach((list) => this.element.classList.remove(...list))
    this.element.classList.add(...STATES[state])
    this.element.dataset.state = state
    this.state = state
  }
}
