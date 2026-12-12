# frozen_string_literal: true

# O SERVIDOR do jogo (DD-138): o grupo é quem entra nele, não a mesa do VTT. A conta pode ser dona de vários (20/10: o mundo
# novo do zero); os outros entram pelo `codigo`,
# até 5 contas com o dono (`Servidores::Entra` trava a linha). O mapa do mundo é o `ServidorMapa`: a semente fica aqui.
class Servidor < ApplicationRecord
  LIMITE_DE_CONTAS = 5
  # sem 0/O e 1/I/L, para ditar o código sem engano
  ALFABETO_DO_CODIGO = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'
  TAMANHO_DO_CODIGO = 6

  belongs_to :dono, class_name: 'User', foreign_key: :user_id, inverse_of: :servidores
  has_many :participantes, class_name: 'ServidorParticipante', dependent: :destroy
  has_one :mapa, class_name: 'ServidorMapa', dependent: :destroy
  # o RELÓGIO (DD-149): a âncora do dia e da hora, que andam no servidor com ou sem gente online
  has_one :mundo, dependent: :destroy
  # a VILA (o resto do DD-138): os sobreviventes, as necessidades, a coleta e o acampamento das contas do servidor
  has_one :vila, dependent: :destroy
  # a CASCA em blocos do mundo (DD-150): onde moram os coletáveis e as fogueiras (`Servidores::Casca`)
  has_one :mapa_em_blocos, class_name: 'BattleMap', dependent: :destroy

  validates :nome, presence: true
  validates :codigo, presence: true, uniqueness: true
  validates :semente, numericality: { only_integer: true, greater_than_or_equal_to: -2**31, less_than: 2**31 }

  def self.codigo_novo
    Array.new(TAMANHO_DO_CODIGO) { ALFABETO_DO_CODIGO[SecureRandom.random_number(ALFABETO_DO_CODIGO.size)] }.join
  end

  # o código como a pessoa digitou: maiúsculas, sem espaço nem hífen
  def self.normaliza_codigo(texto)
    texto.to_s.upcase.gsub(/[\s-]/, '')
  end

  def membro?(user)
    return false if user.nil?

    user_id == user.id || participantes.exists?(user_id: user.id)
  end

  def contas
    1 + participantes.count
  end

  def para_api(user = nil)
    {
      id: id,
      nome: nome,
      codigo: codigo,
      semente: semente,
      limite: LIMITE_DE_CONTAS,
      dono: { user_id: user_id, nome: nome_da(dono) },
      sou_dono: !user.nil? && user.id == user_id,
      participantes: participantes.includes(:user).order(:id).map { |p| { user_id: p.user_id, nome: nome_da(p.user) } },
      # a âncora e o agora do servidor (o desvio do relógio de quem lê): a hora sai de conta no front (`relogioDoMundo.ts`)
      relogio: mundo && { ancora: mundo.para_api, agora_servidor: Time.current.utc.iso8601(3) },
      # o mapa em blocos dos coletáveis e das fogueiras (nasce com a vila, na primeira entrada; até lá, nulo)
      mapa_em_blocos_id: mapa_em_blocos&.id,
    }
  end

  private

  def nome_da(conta)
    conta.username.presence || conta.name
  end
end
