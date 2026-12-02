import { Controller } from "@hotwired/stimulus"

// Asks its turbo-frame to load `url` after a moment: a panel waiting on the engine
// (MissedShotsController) asks again until the answer is in. Each answer carries a
// fresh url, so the frame's src changes and Turbo loads it. Closing the dialog
// empties the frame, which disconnects this and stops the asking.
export default class extends Controller {
  static values = { url: String, delay: { type: Number, default: 700 } }

  connect() {
    this.timer = setTimeout(() => {
      const frame = this.element.closest("turbo-frame")
      if (frame) frame.src = this.urlValue
    }, this.delayValue)
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}
