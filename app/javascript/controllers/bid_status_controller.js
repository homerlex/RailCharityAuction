import { Controller } from "@hotwired/stimulus"

// Computes the personal banner ("You're the high bidder" / "You've been outbid" / "You won" ...) in
// the browser, from the neutral panel's data attributes and the current user's id in
// <meta name="current-user-id">. When the panel is replaced by a broadcast, only the bid input's min
// and the hint text change, so whatever the user is typing is kept.
//
// Bidding is over once the panel says it isn't biddable (closed, cancelled, or past ends_at) or the
// countdown reaches zero. From then on the banner reports the outcome and never asks for a bid.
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
    if (panel.dataset.biddable !== "true") this.biddingOver = true
    this.renderBanner()

    const minCents = parseInt(panel.dataset.minNextBidCents, 10)
    if (this.hasInputTarget && !Number.isNaN(minCents)) this.inputTarget.min = (minCents / 100).toFixed(2)
    if (this.hasHintTarget) this.hintTarget.textContent = `Minimum bid: ${panel.dataset.minNextBid}`
    if (this.biddingOver) this.hideForm()
  }

  // The countdown reached zero (countdown:ended). The server's close broadcast follows shortly.
  ended() {
    this.biddingOver = true
    this.renderBanner()
    this.hideForm()
  }

  renderBanner() {
    if (!this.hasBannerTarget || !this.hasPanelTarget) return
    const panel = this.panelTarget
    const [text, kind] = bannerFor({
      userId: this.currentUserId,
      highBidderId: panel.dataset.highBidderId || "",
      reserveMet: panel.dataset.reserveMet !== "false",
      status: panel.dataset.status || "active",
      over: Boolean(this.biddingOver),
      hasBid: this.hasBidValue,
    })
    this.bannerTarget.textContent = text
    this.bannerTarget.className = `bid-banner bid-banner-${kind}`
    this.bannerTarget.hidden = text === ""
  }

  hideForm() {
    if (this.hasFormTarget) this.formTarget.hidden = true
    if (this.hasEndedTarget) this.endedTarget.hidden = false
  }
}

// Returns [text, kind] for the viewer; ["", ""] means no banner.
function bannerFor({ userId, highBidderId, reserveMet, status, over, hasBid }) {
  const none = ["", ""]
  if (!userId) return none
  const isHigh = highBidderId !== "" && highBidderId === userId

  if (status === "cancelled") return hasBid ? ["This auction was cancelled.", "ended"] : none

  if (status === "sold") {
    if (isHigh) return ["You won this auction! See My Activity for payment and shipping.", "winning"]
    return hasBid ? ["This auction has ended. You didn't win.", "outbid"] : none
  }

  if (status === "unsold") {
    if (isHigh) return ["The auction ended without meeting the reserve, so there is no winner.", "ended"]
    return hasBid ? ["This auction ended without a winner.", "ended"] : none
  }

  if (over) {
    // Still active on the server: past ends_at, waiting for the close job.
    if (isHigh && reserveMet) return ["The auction has ended. You're the high bidder; the result is being finalized.", "winning"]
    if (isHigh) return ["The auction has ended without meeting the reserve.", "ended"]
    return hasBid ? ["The auction has ended. You were outbid.", "outbid"] : none
  }

  if (isHigh && !reserveMet) {
    // The high bidder may raise their own bid until the hidden reserve is met.
    return ["You're the high bidder, but the reserve isn't met yet. Raise your bid to try to meet it.", "reserve"]
  }
  if (isHigh) return ["You're the high bidder", "winning"]
  return hasBid ? ["You've been outbid", "outbid"] : none
}
