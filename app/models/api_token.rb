class ApiToken < ApplicationRecord
  belongs_to :user

  validates :name, presence: true, length: { maximum: 80 }
  validates :token_digest, presence: true, uniqueness: true

  attr_reader :plain_token

  scope :usable, -> { where(revoked_at: nil).where("api_tokens.expires_at IS NULL OR api_tokens.expires_at > ?", Time.current) }

  def self.digest(token) = Digest::SHA256.hexdigest(token.to_s)

  # Creates a token and keeps the plain value on the instance, so it can be shown once.
  def self.issue!(user:, name:, expires_at: nil)
    plain = "rca_#{SecureRandom.base58(32)}"
    create!(user: user, name: name, expires_at: expires_at, token_digest: digest(plain)).tap do |token|
      token.instance_variable_set(:@plain_token, plain)
    end
  end

  # Returns the token record for a usable token that belongs to an admin, or nil.
  def self.authenticate(plain)
    return nil if plain.blank?

    usable.find_by(token_digest: digest(plain))
  end

  def revoked? = revoked_at.present?
  def expired? = expires_at.present? && expires_at <= Time.current
  def revoke! = update!(revoked_at: Time.current)

  def status
    return "revoked" if revoked?
    return "expired" if expired?

    "active"
  end
end
