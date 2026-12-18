module Listings
  # Pushes the viewer-neutral parts of the item page (price panel and bid history).
  # Never per-user content, never the bid form (plan §3.3).
  class Broadcast
    # Turns broadcasts off for the block (used by the demo seed script, which places many bids).
    def self.silence
      previous = Thread.current[:listings_broadcast_silenced]
      Thread.current[:listings_broadcast_silenced] = true
      yield
    ensure
      Thread.current[:listings_broadcast_silenced] = previous
    end

    def self.call(listing)
      return if Thread.current[:listings_broadcast_silenced]

      Turbo::StreamsChannel.broadcast_replace_to(
        listing, target: ActionView::RecordIdentifier.dom_id(listing, :panel),
        partial: "listings/panel", locals: { listing: listing }
      )
      Turbo::StreamsChannel.broadcast_replace_to(
        listing, target: ActionView::RecordIdentifier.dom_id(listing, :history),
        partial: "listings/history", locals: { listing: listing }
      )
    end
  end
end
