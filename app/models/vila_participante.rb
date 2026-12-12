# frozen_string_literal: true

# Quem joga numa vila (L1.7, DD-51): a conta. O limite de 5 fica em `Vilas::Entra`, que trava a linha da vila.
class VilaParticipante < ApplicationRecord
  belongs_to :vila
  belongs_to :user

  validates :user_id, uniqueness: { scope: :vila_id }
end
