module ApplicationHelper
  include Pagy::Frontend

  def money(cents) = Money.format(cents)

  # "2d 4h", "3h 12m", "45m", "Ended"
  def time_left(listing, now = Time.current)
    return "Ended" unless listing.biddable?(now)

    seconds = listing.remaining_seconds(now)
    days, rem = seconds.divmod(86_400)
    hours, rem = rem.divmod(3_600)
    minutes = rem / 60
    if days.positive? then "#{days}d #{hours}h"
    elsif hours.positive? then "#{hours}h #{minutes}m"
    elsif minutes.positive? then "#{minutes}m"
    else "< 1m"
    end
  end

  def status_badge(status, label = nil)
    tag.span(label || status.to_s.humanize, class: "badge badge-#{status.to_s.dasherize}")
  end

  # Reserve badge for bidders: "Reserve not met" / "Reserve met", never the amount.
  def reserve_badge(listing)
    return unless listing.reserve?

    listing.reserve_met? ? status_badge(:reserve_met, "Reserve met") : status_badge(:reserve_not_met, "Reserve not met")
  end

  def listing_state_badge(listing)
    if listing.finalizing? then status_badge(:finalizing, "Ended, finalizing")
    elsif listing.sold? then status_badge(:sold, "Sold")
    elsif listing.unsold? then status_badge(:unsold, listing.high_bid_id ? "Reserve not met" : "No sale")
    elsif listing.cancelled? then status_badge(:cancelled)
    elsif listing.draft? then status_badge(:draft)
    end
  end

  def listing_thumbnail(listing, css_class: "thumb")
    photo = listing.photos.first
    if photo
      image_tag(url_for(photo), alt: listing.title, class: css_class, loading: "lazy")
    else
      tag.div(listing.category&.name.to_s.first || "?", class: "#{css_class} placeholder", aria: { hidden: true })
    end
  end

  def nav_link(label, path, **options)
    active = current_page?(path)
    link_to label, path, class: [ "nav-link", ("active" if active) ], **options
  end

  def local_time(time, format: :short)
    return "" unless time

    tag.time(l(time.in_time_zone, format: format), datetime: time.utc.iso8601)
  end
end
