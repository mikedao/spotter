import { Controller } from "@hotwired/stimulus"

// The live range screen's plot panel: a "plot it" link loads a capture into the
// dialog's turbo-frame (ShotsController#plot) and the dialog opens over the range
// screen - the page, its sound and camera carry on. Once scored, the frame shows
// the result (data-plot-done) and the dialog closes itself. "Missed shot" posts
// into the same frame (MissedShotsController): waiting, then the capture to plot -
// or the engine's own score, shown for a moment the same way.
// While it is open the shot clock holds (plot-dialog:open / plot-dialog:close on
// window, shot_clock_controller.js): plotting isn't the shooter's time.
export default class extends Controller {
  static targets = [ "frame" ]

  connect() {
    this.closed = () => window.dispatchEvent(new CustomEvent("plot-dialog:close"))
    this.element.addEventListener("close", this.closed)   // close() and Esc alike
    this.loaded = () => {
      if (!this.element.open) {
        this.element.showModal()
        window.dispatchEvent(new CustomEvent("plot-dialog:open"))
      }
      if (this.frameTarget.querySelector("[data-plot-done]")) {
        setTimeout(() => this.close(), 2000)
      }
    }
    this.frameTarget.addEventListener("turbo:frame-load", this.loaded)
  }

  disconnect() {
    this.frameTarget.removeEventListener("turbo:frame-load", this.loaded)
    this.element.removeEventListener("close", this.closed)
  }

  close() {
    if (this.element.open) this.element.close()
    this.frameTarget.innerHTML = ""
    this.frameTarget.removeAttribute("src")
  }
}
