import { Controller } from "@hotwired/stimulus"

// Computes the personal banner ("You're the high bidder" / "You've been outbid") in the browser,
// from the neutral panel's data-high-bidder-id and the current user's id in <meta name="current-user-id">.
// When the panel is replaced by a broadcast, only the bid input's min and the hint text change,
// so whatever the user is typing is kept.
export default class extends Controller {
  static targets = ["panel", "banner", "form", "input", "hint", "ended"]
  static values = { hasBid: Boolean }

  panelTargetConnected() {
    this.refresh()
  }

  get currentUserId() {
    return document.querySelector('meta[name="current-user-id"]')?.content || ""
  }

  refresh() {
    if (!this.hasPanelTarget) return
    const panel = this.panelTarget
    const highBidderId = panel.dataset.highBidderId || ""
    this.renderBanner(highBidderId, panel.dataset.reserveMet !== "false")

    const minCents = parseInt(panel.dataset.minNextBidCents, 10)
    if (this.hasInputTarget && !Number.isNaN(minCents)) this.inputTarget.min = (minCents / 100).toFixed(2)
    if (this.hasHintTarget) this.hintTarget.textContent = `Minimum bid: ${panel.dataset.minNextBid}`
    if (panel.dataset.biddable !== "true") this.ended()
  }

  renderBanner(highBidderId, reserveMet) {
    if (!this.hasBannerTarget) return
    const userId = this.currentUserId
    let text = ""
    let kind = ""
    if (userId && highBidderId && highBidderId === userId && !reserveMet) {
      // The high bidder may raise their own bid until the hidden reserve is met.
      text = "You're the high bidder, but the reserve isn't met yet. Raise your bid to try to meet it."
      kind = "reserve"
    } else if (userId && highBidderId && highBidderId === userId) {
      text = "You're the high bidder"
      kind = "winning"
    } else if (userId && this.hasBidValue) {
      text = "You've been outbid"
      kind = "outbid"
    }
    this.bannerTarget.textContent = text
    this.bannerTarget.className = `bid-banner bid-banner-${kind}`
    this.bannerTarget.hidden = text === ""
  }

  ended() {
    if (this.hasFormTarget) this.formTarget.hidden = true
    if (this.hasEndedTarget) this.endedTarget.hidden = false
  }
}
