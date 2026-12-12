# frozen_string_literal: true

# Uma resposta do ZaraGod (ver `Assistente::Responde`): o `tipo` é 'chat' (o assistente do site) ou 'wiki' (a ajuda
# na escrita dos artigos, `Assistente::RedigeWiki`); cada tipo tem o seu limite diário.
class AssistenteUso < ApplicationRecord
  TIPOS = %w[chat wiki criacao].freeze

  belongs_to :user

  validates :tipo, inclusion: { in: TIPOS }

  scope :de_hoje, -> { where('assistente_usos.created_at >= ?', Time.zone.now.beginning_of_day) }
  scope :do_tipo, ->(tipo) { where(tipo: tipo) }
end
