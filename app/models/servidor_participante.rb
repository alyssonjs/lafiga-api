# frozen_string_literal: true

# Quem entrou no servidor pelo código (DD-138). O dono não tem linha aqui; o limite fica em `Servidores::Entra`.
class ServidorParticipante < ApplicationRecord
  belongs_to :servidor
  belongs_to :user

  validates :user_id, uniqueness: { scope: :servidor_id }
end
