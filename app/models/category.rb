class Category < ApplicationRecord
  has_many :listings, dependent: :restrict_with_error

  validates :name, presence: true, uniqueness: true, length: { maximum: 80 }
  validates :slug, presence: true, uniqueness: true, format: { with: /\A[a-z0-9-]+\z/ }

  before_validation { self.slug = name.to_s.parameterize if slug.blank? && name.present? }

  scope :ordered, -> { order(:position, :name) }

  def to_param = slug
end
