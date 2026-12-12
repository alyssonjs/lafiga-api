# frozen_string_literal: true

# Os eventos medidos da primeira noite: uma linha gravada nunca é alterada nem apagada.
class VilaTelemetria < ApplicationRecord
  self.table_name = 'vila_telemetria'

  EVENTOS = %w[tut_passo_abriu tut_passo_fechou tut_dica tut_falha tut_recusa tut_escolha tut_mao
               tut_concluido_ativo tut_pulou tut_gelada tut_morte tut_volta tut_saiu tut_manha].freeze

  belongs_to :vila
  belongs_to :sobrevivente

  validates :evento, inclusion: { in: EVENTOS }
  validates :minuto, :t_real_s, :online, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :modo, inclusion: { in: %w[completo curto pulado] }
  validates :passo, length: { maximum: 60 }, allow_nil: true
  validate :dados_pequenos
  before_destroy :recusa_exclusao

  def readonly?
    persisted? || super
  end

  private

  def dados_pequenos
    errors.add(:dados, 'devem ter até 2 KB') unless dados.is_a?(Hash) && dados.to_json.bytesize <= 2048
  end

  def recusa_exclusao
    errors.add(:base, 'a telemetria não pode ser apagada')
    throw :abort
  end
end
