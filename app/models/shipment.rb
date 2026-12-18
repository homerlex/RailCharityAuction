# A shipment's state, its single-row transitions and read-only rules. Workflows that lock the order
# too, send mail or enqueue jobs live in app/services/shipping (Request, UpdateAddress, Deliver,
# MarkFailed, CreateForOrder).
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

  # Paid but no label yet (shown as "awaiting shipment").
  scope :awaiting_label, -> { where(status: %w[pending requested]) }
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

  # The request sent under the current key (string keys, as stored): saved by the first call under the
  # key and resent by every retry under it, so a key never carries two payloads. Built from the current
  # address and parcel only when no call has used this key yet (nil request_payload).
  def payload_for_request
    request_payload || { "address" => address.stringify_keys, "parcel" => parcel.stringify_keys }
  end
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

  # Logs a call to the processor before it is made: one shipment_attempts row per call, and saves the
  # request payload the first time the key is used. Returns nil (and logs nothing) unless the shipment
  # is still requested without a label, e.g. after a refund cancelled it while the job was queued.
  def record_attempt!(at: Time.current)
    with_lock do
      next unless requested? && tracking_number.blank?

      update!(attempts_count: attempts_count + 1, last_attempted_at: at, request_payload: payload_for_request)
      attempts.create!(attempt_number: attempts_count, idempotency_key: idempotency_key)
    end
  end

  def label_created!(tracking_number:, carrier:)
    transition_to!(:label_created, tracking_number: tracking_number, carrier: carrier, last_error: nil, last_error_kind: nil)
  end

  def mark_in_transit!(at: Time.current) = transition_to!(:in_transit, shipped_at: at)

  def mark_failed!(message:, kind:)
    transition_to!(:failed, last_error: message, last_error_kind: kind)
  end

  # The provider rejected the last call because it already holds a different request under this key.
  # Only an admin can move on (Shipping::Request.retry with new_key: true), after checking with the
  # carrier that no label exists for the earlier request.
  def idempotency_conflict? = failed? && attempts.last&.idempotency_conflict?

  # The key changes only after a permanent failure plus an address edit since the last call (plan §6.5).
  # Used by Shipping::Request.retry and shown on the shipment page.
  def rotate_key_for_retry?
    failed? && last_error_permanent? && address_updated_at.present? &&
      (last_attempted_at.nil? || address_updated_at > last_attempted_at)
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
