import { Controller } from "@hotwired/stimulus"

// "Since last shot" (ShotClockComponent): counts up from the shot's age as the
// server saw it, so the two clocks need not agree. With a plan's pace (from / to)
// it is grey before the window, green in it, amber past it; without one, grey.
// It beeps at each of `beeps` (seconds) through the announcer (announcer:tone -
// played only while Sound is on): a high note, the last of several a lower one.
// A clock that starts past a beep (the panel was redrawn) skips it.
// STOPPED (scoring paused, `stopped`): "–:––", no beeps; the server starts it again
// at Resume. HELD while the plot dialog is open (plot-dialog:open / :close): the
// time stands still and no beep sounds; closed without plotting it carries on from
// there (a plotted shot redraws the panel, counting from when it was placed).
// On the target's paper (light in dark mode too): light colours only.
const STATES = {
  early: [ "border-gray-300", "bg-white/90", "text-gray-700" ],
  window: [ "border-green-600", "bg-green-50/95", "text-green-800" ],
  late: [ "border-amber-500", "bg-amber-50/95", "text-amber-800" ]
}
const CAP_S = 600   // after 10 minutes (a break, a card change): "10:00+", no more counting

export default class extends Controller {
  static targets = [ "time", "label" ]
  static values = { ageMs: Number, from: Number, to: Number, beeps: Array, stopped: Boolean }

  connect() {
    if (this.stoppedValue) return this.paint("early")   // "–:––" as rendered
    this.started = performance.now() - this.ageMsValue
    const beeps = [ ...this.beepsValue ].sort((a, b) => a - b)
    const last = beeps.length > 1 ? beeps[beeps.length - 1] : null
    // the beeps still to come: not the ones already due before this clock started
    this.pending = beeps.filter((s) => s * 1000 > this.ageMsValue)
                        .map((s) => ({ at: s, kind: s === last ? "rhythm_late" : "rhythm" }))
    this.state = null
    this.held = null
    this.label = this.labelTarget.textContent
    this.hold = () => this.holdClock()
    this.release = () => this.releaseClock()
    window.addEventListener("plot-dialog:open", this.hold)
    window.addEventListener("plot-dialog:close", this.release)
    this.tick()
    // redrawn while a hole is being plotted (the plotted shot itself): held from the start
    if (document.querySelector("dialog[data-controller~='plot-dialog'][open]")) this.holdClock()
    this.timer = setInterval(() => this.tick(), 250)
  }

  disconnect() {
    clearInterval(this.timer)
    window.removeEventListener("plot-dialog:open", this.hold)
    window.removeEventListener("plot-dialog:close", this.release)
  }

  holdClock() {
    if (this.held !== null) return
    this.tick()
    this.held = performance.now()
    this.labelTarget.textContent = "plotting"
    this.element.dataset.held = "true"
  }

  releaseClock() {
    if (this.held === null) return
    this.started += performance.now() - this.held   // the time it stood still doesn't count
    this.held = null
    this.labelTarget.textContent = this.label
    delete this.element.dataset.held
    this.tick()
  }

  tick() {
    if (this.held !== null) return
    const elapsed = (performance.now() - this.started) / 1000
    const seconds = Math.floor(elapsed)
    this.timeTarget.textContent = seconds >= CAP_S ? "10:00+"
      : `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`

    while (this.pending.length && elapsed >= this.pending[0].at) {
      const { kind } = this.pending.shift()
      window.dispatchEvent(new CustomEvent("announcer:tone", { detail: { kind } }))
    }

    const paced = this.hasFromValue && this.hasToValue
    this.paint(!paced || seconds < this.fromValue ? "early" : seconds < this.toValue ? "window" : "late")
  }

  paint(state) {
    if (state === this.state) return
    Object.values(STATES).forEach((list) => this.element.classList.remove(...list))
    this.element.classList.add(...STATES[state])
    this.element.dataset.state = state
    this.state = state
  }
}
