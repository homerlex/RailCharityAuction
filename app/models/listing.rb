class Listing < ApplicationRecord
  include StateMachine
  include MoneyAttributes

  PHOTO_CONTENT_TYPES = %w[image/jpeg image/png image/webp].freeze
  MAX_PHOTO_SIZE = 10.megabytes
  MAX_PHOTOS = 10
  LOCKED_WHEN_BIDS = %w[starting_price_cents min_increment_cents reserve_price_cents].freeze

  belongs_to :category
  belongs_to :created_by, class_name: "User"
  belongs_to :high_bid, class_name: "Bid", optional: true
  has_many :bids, dependent: :restrict_with_error
  has_one :order, dependent: :restrict_with_error
  has_many_attached :photos

  enum :status, { draft: "draft", active: "active", sold: "sold", unsold: "unsold", cancelled: "cancelled" },
       default: :draft, validate: true

  transitions draft: %w[active cancelled], active: %w[sold unsold cancelled]

  money_attribute :starting_price, :min_increment, :reserve_price

  validates :title, presence: true, length: { maximum: 120 }
  validates :description, presence: true, length: { maximum: 10_000 }
  validates :starting_price_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :min_increment_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :reserve_price_cents, numericality: { only_integer: true, greater_than_or_equal_to: :starting_price_cents },
                                  allow_nil: true, if: -> { starting_price_cents.to_i.positive? }
  validate :prices_within_max_bid
  validates :ends_at, presence: true
  validate :ends_at_in_future, if: -> { (draft? || active?) && will_save_change_to_ends_at? }
  validate :locked_fields_unchanged, on: :update
  validate :photos_are_valid

  before_validation :sync_current_price
  before_save :sync_current_price

  scope :publicly_visible, -> { where(status: %w[active sold unsold]) }
  # "Active" for bidders means status active AND not yet past ends_at (the close job may lag a minute).
  scope :open_for_bidding, -> { active.where("listings.ends_at > ?", Time.current) }
  scope :awaiting_close, -> { active.where("listings.ends_at <= ?", Time.current) }
  scope :closed, -> { where(status: %w[sold unsold]) }
  scope :ending_soon, ->(within = 24.hours) { open_for_bidding.where("listings.ends_at <= ?", within.from_now) }
  scope :won_by, ->(user) { sold.joins(:order).where(orders: { user_id: user.id }) }
  scope :search, ->(query) {
    next all if query.blank?

    term = "%#{sanitize_sql_like(query.to_s.strip)}%"
    where("listings.title ILIKE :term OR listings.description ILIKE :term", term: term)
  }

  SORTS = {
    "ending" => { ends_at: :asc },
    "newest" => { published_at: :desc },
    "price_asc" => { current_price_cents: :asc },
    "price_desc" => { current_price_cents: :desc }
  }.freeze

  def self.sorted(key) = order(SORTS.fetch(key, SORTS["ending"])).order(:id)

  def ended?(now = Time.current) = !active? || ends_at <= now
  def biddable?(now = Time.current) = active? && ends_at > now
  # Past ends_at but the close job hasn't run yet.
  def finalizing?(now = Time.current) = active? && ends_at <= now
  def closed? = sold? || unsold?
  def editable? = draft? || active?
  def has_bids? = bids_count.positive?

  def remaining_seconds(now = Time.current) = [ (ends_at - now).ceil, 0 ].max

  def self.max_bid_cents = Rails.configuration.x.auctions.max_bid_cents

  def minimum_next_bid_cents
    high_bid_id ? current_price_cents + min_increment_cents : starting_price_cents
  end

  def reserve? = reserve_price_cents.present?

  def reserve_met?
    return true unless reserve?

    high_bid_id.present? && current_price_cents >= reserve_price_cents
  end

  # Moves ends_at to now + N minutes when a bid lands in the last N minutes. No-op when off.
  def extend_for_soft_close!(now)
    minutes = Rails.configuration.x.auctions.soft_close_minutes
    return unless minutes

    window = minutes.minutes
    self.ends_at = now + window if ends_at - now < window
  end

  def winner = sold? ? order&.user : nil

  private
    def sync_current_price
      self.current_price_cents = starting_price_cents if high_bid_id.nil? && starting_price_cents
    end

    def ends_at_in_future
      errors.add(:ends_at, "must be in the future") if ends_at && ends_at <= Time.current
    end

    def locked_fields_unchanged
      return unless bids.exists?

      LOCKED_WHEN_BIDS.each do |field|
        errors.add(field.delete_suffix("_cents"), "can't change once bids exist") if will_save_change_to_attribute?(field)
      end

      if will_save_change_to_ends_at? && ends_at_in_database && ends_at && ends_at < ends_at_in_database
        errors.add(:ends_at, "can only move later once bids exist")
      end
    end

    def photos_are_valid
      return unless photos.attached?

      errors.add(:photos, "can't be more than #{MAX_PHOTOS}") if photos.size > MAX_PHOTOS
      photos.each do |photo|
        unless PHOTO_CONTENT_TYPES.include?(photo.blob.content_type)
          errors.add(:photos, "must be JPEG, PNG or WebP (#{photo.blob.filename} is not)")
        end
        errors.add(:photos, "must each be 10 MB or smaller (#{photo.blob.filename} is not)") if photo.blob.byte_size > MAX_PHOTO_SIZE
      end
    end

    # No price on a listing may be more than the highest bid allowed (it could never be met).
    def prices_within_max_bid
      max = self.class.max_bid_cents
      %w[starting_price_cents min_increment_cents reserve_price_cents].each do |field|
        if self[field].to_i > max
          errors.add(field.delete_suffix("_cents"), "can't be more than #{Money.format(max)}")
        end
      end
    end
end
