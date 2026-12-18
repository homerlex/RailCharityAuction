class Order < ApplicationRecord
  include StateMachine

  ADDRESS_FIELDS = %i[ship_name ship_line1 ship_line2 ship_city ship_region ship_postal_code ship_country].freeze
  PAYABLE_STATUSES = %w[awaiting_payment payment_failed].freeze

  belongs_to :listing
  belongs_to :user
  belongs_to :refunded_by, class_name: "User", optional: true
  has_many :payment_attempts, -> { order(:created_at, :id) }, dependent: :destroy
  has_one :shipment, dependent: :destroy

  enum :status, {
    awaiting_payment: "awaiting_payment", payment_pending: "payment_pending", paid: "paid",
    fulfilled: "fulfilled", payment_failed: "payment_failed", cancelled: "cancelled", refunded: "refunded"
  }, default: :awaiting_payment, validate: true

  transitions awaiting_payment: %w[payment_pending cancelled],
              payment_failed: %w[payment_pending cancelled],
              payment_pending: %w[paid payment_failed],
              paid: %w[fulfilled refunded],
              fulfilled: %w[refunded]

  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :shipping_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :refund_note, presence: true, if: :refunded?

  with_options on: :checkout do
    validates :ship_name, :ship_line1, :ship_city, :ship_region, :ship_postal_code, presence: true
    validates :ship_country, inclusion: { in: ->(_) { Rails.configuration.x.shipping.allowed_countries },
                                          message: "is not a country we ship to" }
  end
  validates(*ADDRESS_FIELDS, length: { maximum: 120 })

  before_validation { self.total_cents = amount_cents.to_i + shipping_cents.to_i }

  scope :awaiting_payment_or_failed, -> { where(status: PAYABLE_STATUSES) }
  scope :counted_as_raised, -> { where(status: %w[paid fulfilled]) }
  # payment_pending with an unknown attempt that has used up its automatic reconcile tries.
  scope :needing_payment_attention, -> {
    payment_pending.where(id: PaymentAttempt.unknown
      .where(reconcile_count: Rails.configuration.x.payments.reconcile_limit..).select(:order_id))
  }

  def payable? = PAYABLE_STATUSES.include?(status)

  def shipping_address = ADDRESS_FIELDS.index_with { |field| self[field] }.compact_blank

  # Address hash handed to the shipping processor.
  def processor_address
    { name: ship_name, line1: ship_line1, line2: ship_line2, city: ship_city, region: ship_region,
      postal_code: ship_postal_code, country: ship_country }
  end

  def latest_payment_attempt = payment_attempts.last

  # An unknown payment that has used up its automatic reconcile tries and needs an admin.
  def needs_payment_attention? = payment_pending? && self.class.needing_payment_attention.exists?(id)
end
