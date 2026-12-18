class User < ApplicationRecord
  has_secure_password

  has_many :sessions, dependent: :destroy
  has_many :bids, dependent: :restrict_with_error
  has_many :orders, dependent: :restrict_with_error
  has_many :api_tokens, dependent: :destroy

  enum :role, { bidder: "bidder", admin: "admin" }, default: :bidder, validate: true

  normalizes :email_address, with: ->(e) { e.strip.downcase }
  normalizes :name, with: ->(n) { n.squish }

  validates :name, presence: true, length: { maximum: 100 }
  validates :email_address, presence: true, uniqueness: true,
                            format: { with: URI::MailTo::EMAIL_REGEXP }, length: { maximum: 255 }
  validates :password, length: { minimum: 8, maximum: 72 }, allow_nil: true

  scope :search, ->(query) {
    next all if query.blank?

    term = "%#{sanitize_sql_like(query.to_s.strip)}%"
    where("users.name ILIKE :term OR users.email_address ILIKE :term", term: term)
  }

  # "Jane Doe" => "J***e". Names of one or two characters show only the first character.
  def masked_name
    clean = name.to_s.strip
    return "***" if clean.empty?
    return "#{clean[0]}***" if clean.length <= 2

    "#{clean[0]}***#{clean[-1]}"
  end

  # Changes the password and ends every other session of this user.
  def change_password!(password:, password_confirmation:, keep_session: nil)
    transaction do
      update!(password: password, password_confirmation: password_confirmation, must_change_password: false)
      sessions.where.not(id: keep_session&.id).destroy_all
    end
  end

  def last_shipping_address
    orders.where.not(ship_line1: nil).order(updated_at: :desc).first&.shipping_address || {}
  end
end
