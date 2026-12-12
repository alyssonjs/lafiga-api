# frozen_string_literal: true

# O MAPA do servidor (DD-138): as edições do `/jogo/mundo` (o `document`, as camadas `alteracoes` e `iluminacao`, como no
# `WorldEdit`) sobre a semente do servidor. Um por servidor; a gravação é otimista pela `revision` (`Servidores::SalvaMapa`).
class ServidorMapa < ApplicationRecord
  belongs_to :servidor

  validates :servidor_id, uniqueness: true

  def para_api
    { revision: revision, document: document, updated_at: updated_at.iso8601(3) }
  end
end
