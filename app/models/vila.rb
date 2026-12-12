# frozen_string_literal: true

# A VILA do grupo (L1.7, DD-51) ou do SERVIDOR (o resto do DD-138): uma por dono, até 5 participantes. O relógio é o
# `Mundo` do dono; cada participante tem o seu sobrevivente (L1.10).
class Vila < ApplicationRecord
  LIMITE_DE_PARTICIPANTES = 5

  belongs_to :group, optional: true
  belongs_to :servidor, optional: true
  has_many :participantes, class_name: 'VilaParticipante', dependent: :destroy
  has_many :sobreviventes, dependent: :destroy

  validates :group_id, uniqueness: true, allow_nil: true
  validates :servidor_id, uniqueness: true, allow_nil: true
  validate :um_dono_so
  validates :nome, presence: true

  # o relógio (a âncora) do dono da vila
  def mundo
    group ? group.mundo : servidor&.mundo
  end

  # os mapas em blocos do dono, onde moram os coletáveis e as fogueiras (L1.12, L1.13). O mundo do servidor ainda não
  # guarda blocos no backend (o passo 2b): nenhum.
  def mapas_em_blocos
    group ? group.battle_maps.where(armazenamento: 'blocos') : BattleMap.where(servidor_id: servidor_id)
  end

  def participante?(user)
    return false if user.nil?

    participantes.exists?(user_id: user.id)
  end

  def para_api
    {
      id: id,
      group_id: group_id,
      servidor_id: servidor_id,
      nome: nome,
      limite: LIMITE_DE_PARTICIPANTES,
      participantes: participantes.includes(:user).order(:id).map do |p|
        { user_id: p.user_id, nome: p.user.username.presence || p.user.name }
      end,
    }
  end

  private

  def um_dono_so
    errors.add(:base, 'a vila é de um grupo ou de um servidor') unless group_id.nil? ^ servidor_id.nil?
  end
end
