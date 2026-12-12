class WorldEdit < ApplicationRecord
  belongs_to :user
  validates :seed, numericality: { only_integer: true }
end
