import { Controller } from "@hotwired/stimulus"

// Counts down from the server-rendered remaining seconds, measured from page load,
// so a wrong client clock doesn't matter. At zero it dispatches "countdown:ended".
export default class extends Controller {
  static targets = ["output"]
  static values = { remainingSeconds: Number }

  connect() {
    this.deadline = performance.now() / 1000 + this.remainingSecondsValue
    this.tick()
    this.timer = setInterval(() => this.tick(), 1000)
  }

  disconnect() {
    clearInterval(this.timer)
  }

  tick() {
    const left = Math.max(0, Math.round(this.deadline - performance.now() / 1000))
    if (left <= 0) {
      clearInterval(this.timer)
      this.outputTarget.textContent = "Ended, finalizing"
      this.dispatch("ended")
      return
    }
    this.outputTarget.textContent = this.format(left)
  }

  format(seconds) {
    const d = Math.floor(seconds / 86400)
    const h = Math.floor((seconds % 86400) / 3600)
    const m = Math.floor((seconds % 3600) / 60)
    const s = seconds % 60
    if (d > 0) return `${d}d ${h}h ${m}m`
    if (h > 0) return `${h}h ${m}m ${s}s`
    return `${m}m ${s}s`
  }
}
