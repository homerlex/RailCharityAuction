class PaymentAttempt < ApplicationRecord
  include StateMachine

  belongs_to :order

  enum :status, { pending: "pending", succeeded: "succeeded", declined: "declined", unknown: "unknown",
                  not_charged: "not_charged" }, default: :pending, validate: true

  transitions pending: %w[succeeded declined unknown], unknown: %w[succeeded not_charged]

  validates :idempotency_key, :form_token, :source_fingerprint, presence: true
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }

  def self.fingerprint(source_token) = Digest::SHA256.hexdigest("card:#{source_token.to_s.delete(' ')}")
end
