class Shipment < ApplicationRecord
  include StateMachine

  SCENARIOS = %w[success slow timeout timeout_after_commit flaky:1 flaky:2 flaky:3 permanent_failure duplicate].freeze

  belongs_to :order
  has_many :attempts, -> { order(:attempt_number) }, class_name: "ShipmentAttempt", dependent: :destroy
  has_one :user, through: :order
  has_one :listing, through: :order

  enum :status, { pending: "pending", requested: "requested", label_created: "label_created",
                  in_transit: "in_transit", delivered: "delivered", failed: "failed", cancelled: "cancelled" },
       default: :pending, validate: true

  enum :last_error_kind, { timeout: "timeout", transient: "transient", permanent: "permanent", stuck: "stuck" },
       prefix: :last_error, validate: { allow_nil: true }

  transitions pending: %w[requested cancelled],
              requested: %w[label_created failed cancelled],
              failed: %w[requested cancelled],
              label_created: %w[in_transit],
              in_transit: %w[delivered]

  validates :simulate_scenario, inclusion: { in: SCENARIOS }, allow_blank: true
  validates :idempotency_key, presence: true

  before_validation { self.simulate_scenario = simulate_scenario.presence }
  after_create :assign_idempotency_key

  scope :stuck, ->(cutoff = Rails.configuration.x.shipping.stuck_after.ago) {
    requested.where("COALESCE(shipments.last_attempted_at, shipments.requested_at) < ?", cutoff)
  }

  # Same test as the `stuck` scope, on this row's current values.
  def stuck?(cutoff = Rails.configuration.x.shipping.stuck_after.ago)
    requested? && (last_attempted_at || requested_at) < cutoff
  end

  def self.key_for(id, generation) = "shipment-#{id}-g#{generation}"

  def address = order.processor_address
  def parcel = Rails.configuration.x.shipping.default_parcel
  # The address can change before the first request, or after a permanent failure (the provider
  # rejected the request, so no label exists, and the next retry uses a new key: see
  # rotate_key_for_retry?). Not after a timeout or a stuck request: the provider may already hold a
  # label for the old address under the current key, so the retry must resend the same payload.
  def address_editable? = pending? || (failed? && last_error_permanent?)

  # A label the processor made after the shipment was cancelled (refund during the call): it must be
  # voided with the carrier by hand.
  def label_after_cancellation? = cancelled? && tracking_number.present?

  def request!(at: Time.current)
    transition_to!(:requested, requested_at: at)
  end

  # Logs a call to the processor before it is made: one shipment_attempts row per call. Returns nil
  # (and logs nothing) unless the shipment is still requested without a label, e.g. after a refund
  # cancelled it while the job was queued.
  def record_attempt!(at: Time.current)
    with_lock do
      next unless requested? && tracking_number.blank?

      update!(attempts_count: attempts_count + 1, last_attempted_at: at)
      attempts.create!(attempt_number: attempts_count, idempotency_key: idempotency_key)
    end
  end

  def label_created!(tracking_number:, carrier:)
    transition_to!(:label_created, tracking_number: tracking_number, carrier: carrier, last_error: nil, last_error_kind: nil)
  end

  def mark_in_transit!(at: Time.current) = transition_to!(:in_transit, shipped_at: at)

  # Locks the order first (lock order: order -> shipment) so its status is current: a refunded
  # order stays refunded, and only a paid one becomes fulfilled.
  def mark_delivered!(at: Time.current)
    paid_order = order
    paid_order.with_lock do
      transition_to!(:delivered, delivered_at: at)
      paid_order.transition_to!(:fulfilled) if paid_order.paid?
    end
  end

  def mark_failed!(message:, kind:)
    transition_to!(:failed, last_error: message, last_error_kind: kind)
  end

  # The key changes only after a permanent failure plus an address edit since the last call (plan §6.5).
  def rotate_key_for_retry?
    failed? && last_error_permanent? && address_updated_at.present? &&
      (last_attempted_at.nil? || address_updated_at > last_attempted_at)
  end

  def retry!(at: Time.current)
    with_lock do
      raise InvalidTransition, "only failed shipments can be retried" unless failed?

      key = {}
      if rotate_key_for_retry?
        key = { key_generation: key_generation + 1, idempotency_key: self.class.key_for(id, key_generation + 1) }
      end
      transition_to!(:requested, requested_at: at, reconcile_count: 0, **key)
    end
  end

  # Locks order then shipment (the lock order) and checks editability against the current status.
  def update_address!(attributes)
    shipping_order = order
    shipping_order.with_lock do
      lock!
      unless address_editable?
        raise InvalidTransition, "the address can only change before the shipment is requested, or after a permanent failure"
      end

      shipping_order.assign_attributes(attributes.to_h.stringify_keys.slice(*Order::ADDRESS_FIELDS.map(&:to_s)))
      shipping_order.save!(context: :checkout)
      update!(address_updated_at: Time.current)
    end
  rescue ActiveRecord::RecordInvalid
    shipping_order.restore_attributes # leave the order clean so it can be locked again
    raise
  end

  def effective_scenario
    scenario = simulate_scenario unless Rails.env.production?
    scenario.presence || Rails.configuration.x.shipping_stub.scenario.presence || "success"
  end

  private
    # The key needs the id, so it is written right after insert (the column is NOT NULL, so a
    # temporary key is set first by Shipping::CreateForOrder).
    def assign_idempotency_key
      update_column(:idempotency_key, self.class.key_for(id, key_generation)) if idempotency_key.start_with?("tmp-")
    end
end
