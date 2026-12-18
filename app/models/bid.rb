class Bid < ApplicationRecord
  belongs_to :listing, counter_cache: true
  belongs_to :user

  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }

  scope :highest_first, -> { order(amount_cents: :desc) }
end
