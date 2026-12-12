# frozen_string_literal: true

# A configuração do ZaraGod editável pelo admin (uma linha só): a PERSONALIDADE (quem ele é e como fala). Vazia, vale
# a do código (`Assistente::Persona::PERSONALIDADE_PADRAO`). Os limites de segurança não passam por aqui.
class AssistenteConfiguracao < ApplicationRecord
  self.table_name = 'assistente_configuracoes'

  PERSONALIDADE_MAXIMA = 8_000

  belongs_to :updated_by, class_name: 'User', optional: true

  validates :personalidade, length: { maximum: PERSONALIDADE_MAXIMA }

  def self.atual
    order(:id).first_or_initialize
  end

  def self.personalidade_efetiva
    atual.personalidade_efetiva
  end

  def personalizada?
    personalidade.to_s.strip.present?
  end

  def personalidade_efetiva
    personalizada? ? personalidade.strip : Assistente::Persona::PERSONALIDADE_PADRAO
  end
end
