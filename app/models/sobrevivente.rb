# frozen_string_literal: true

# O SOBREVIVENTE (L1.10, `sobrevivencia.md` §4.1): criado do zero, um por conta em cada vila; não é o `Character` do VTT
# (DD-01). Sem classe até a escolha depois da 1ª defesa (R6, `Sobreviventes::Classe`); com antecedente (DD-112): a matriz padrão nos 6 atributos mais o bônus do antecedente (o 2024,
# DD-116, guardado em `bonus_de_atributo` e já somado em `atributos`), 2 perícias livres da lista mais as do antecedente
# que são da vila, a proficiência +2 e PV = 8 + mod. de CON (RC-06). A raça é do catálogo de Lafiga, só com os traços que a
# sobrevivência lê (DD-06), copiados em `tracos` na criação (`Sobreviventes::Raca`). O sobrevivente de antes do DD-112
# (sem `antecedente`) continua válido com as 2 perícias e sem bônus; o `Sobreviventes::Cria` exige o antecedente.
class Sobrevivente < ApplicationRecord
  ATRIBUTOS = %w[str dex con int wis cha].freeze
  MATRIZ_PADRAO = [15, 14, 13, 12, 10, 8].freeze
  # as ids do `config/skills.yml`: Atletismo, Sobrevivência, Natureza, Medicina, Percepção, Furtividade
  PERICIAS = %w[athletics survival nature medicine perception stealth].freeze
  PERICIAS_NA_CRIACAO = 2
  PROFICIENCIA = 2
  # os traços de personalidade do PHB que o jogador escreve (opcionais, texto curto)
  TRACOS_PESSOAIS = %w[personalidade ideal vinculo defeito].freeze
  TRACO_MAXIMO = 300
  PV_BASE = 8
  EXAUSTAO_MAXIMA = 6

  belongs_to :vila
  belongs_to :user
  has_many :itens, class_name: 'SobreviventeItem', dependent: :destroy
  has_many :equipados, class_name: 'SobreviventeEquipado', dependent: :destroy

  validates :user_id, uniqueness: { scope: :vila_id }
  validates :nome, presence: true, length: { maximum: 40 }
  validates :raca, presence: true
  validates :proficiencia, numericality: { only_integer: true, greater_than: 0 }
  validates :pv_max, numericality: { only_integer: true, greater_than: 0 }
  validates :pv, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :exaustao, numericality: { only_integer: true, greater_than_or_equal_to: 0,
                                       less_than_or_equal_to: EXAUSTAO_MAXIMA }
  validates :dados_de_vida, :meios_dias_sem_comer, :agua_ml_hoje, :horas_vividas_sem_descanso, :periodos_seguidos,
            :corpo_min_online, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validate :atributos_pela_matriz_padrao
  validate :pericias_da_lista
  validates :antecedente, inclusion: { in: ->(_) { Sobreviventes::Antecedente::IDS } }, allow_nil: true
  # a classe (R6): uma das 3 de `config/mundo/classes.json`, nil até a escolha depois da 1ª defesa
  validates :classe, inclusion: { in: ->(_) { Sobreviventes::Classe::IDS } }, allow_nil: true
  validate :tracos_pessoais_validos
  validate :bonus_de_atributo_do_2024
  validate :pv_ate_o_maximo

  # O modificador do 5e: (valor − 10) / 2, arredondado para baixo (a divisão inteira do Ruby já arredonda para baixo).
  def self.modificador(valor)
    (valor.to_i - 10).div(2)
  end

  def self.pv_iniciais(con)
    [PV_BASE + modificador(con), 1].max
  end

  def modificador(atributo)
    self.class.modificador(atributos.fetch(atributo.to_s))
  end

  # as perícias da criação mais as que a classe deu (R6); o antecedente "mais tarde" ainda não conta
  def proficiente?(pericia)
    pericias.include?(pericia.to_s) || Array(pericias_da_classe).include?(pericia.to_s)
  end

  # O peso do inventário em gramas inteiros (o `items.weight_kg` é decimal; nada de ponto flutuante).
  def peso_g
    itens.includes(:item).sum { |i| i.peso_g }
  end

  def para_api
    {
      id: id,
      vila_id: vila_id,
      user_id: user_id,
      nome: nome,
      aparencia: aparencia,
      raca: raca,
      sub_raca: sub_raca,
      tracos: tracos,
      atributos: atributos,
      modificadores: ATRIBUTOS.index_with { |a| modificador(a) },
      pericias: pericias,
      antecedente: antecedente,
      tracos_pessoais: tracos_pessoais,
      bonus_de_atributo: bonus_de_atributo,
      pericias_mais_tarde: pericias_mais_tarde,
      ferramentas: ferramentas,
      proficiencia: proficiencia,
      classe: Sobreviventes::Classe.para_api(self),
      pv: pv,
      pv_max: pv_max,
      dados_de_vida: dados_de_vida,
      exaustao: exaustao,
      come_da_pilha: come_da_pilha,
      peso_g: peso_g,
      itens: itens.includes(:item).order(:id).map(&:para_api),
      equipamento: Sobreviventes::Equipamento.para_api(self),
      # a edição (`06` §1): a janela dos 7 dias e a troca única do nome
      criado_em: created_at&.iso8601,
      nome_ja_mudou: nome_mudado_em.present?,
    }
  end

  private

  def atributos_pela_matriz_padrao
    unless atributos.is_a?(Hash) && atributos.keys.map(&:to_s).sort == ATRIBUTOS.sort
      errors.add(:atributos, "precisam ser os 6: #{ATRIBUTOS.join(', ')}")
      return
    end
    bonus = bonus_de_atributo.is_a?(Hash) ? bonus_de_atributo : {}
    base = atributos.map { |k, v| v.is_a?(Integer) ? v - bonus.fetch(k.to_s, 0).to_i : nil }
    return if base.compact.sort == MATRIZ_PADRAO.sort

    errors.add(:atributos, "precisam ser a matriz padrão (#{MATRIZ_PADRAO.join(', ')}), cada valor uma vez, mais o bônus do antecedente")
  end

  # as 2 livres mais as do antecedente que são da vila (§4.1); sem antecedente (antes do DD-112), só as 2
  def pericias_da_lista
    lista = Array(pericias)
    do_antecedente = Sobreviventes::Antecedente::IDS.include?(antecedente) ? Sobreviventes::Antecedente.pericias_da_vila(antecedente) : []
    total = PERICIAS_NA_CRIACAO + do_antecedente.size
    ok = lista.size == total && lista.uniq.size == lista.size && (lista - PERICIAS).empty? && (do_antecedente - lista).empty?
    return if ok

    errors.add(:pericias, "precisam ser #{PERICIAS_NA_CRIACAO} diferentes entre #{PERICIAS.join(', ')}, " \
                          'além das do antecedente (a repetida se troca por outra)')
  end

  # vazio (antes do DD-112) ou um dos modos do 2024: +2/+1 ou +1/+1/+1, em atributos diferentes (as chaves do Hash)
  def bonus_de_atributo_do_2024
    b = bonus_de_atributo
    modos = Sobreviventes::Antecedente::MODOS.values.map(&:sort)
    ok = b.is_a?(Hash) && (b.empty? || ((b.keys.map(&:to_s) - ATRIBUTOS).empty? && modos.include?(b.values.sort)))
    errors.add(:bonus_de_atributo, 'é +2/+1 ou +1/+1/+1 em atributos diferentes') unless ok
  end

  def tracos_pessoais_validos
    h = tracos_pessoais
    ok = h.is_a?(Hash) && (h.keys.map(&:to_s) - TRACOS_PESSOAIS).empty? &&
         h.values.all? { |v| v.is_a?(String) && v.length <= TRACO_MAXIMO }
    errors.add(:tracos_pessoais, "são #{TRACOS_PESSOAIS.join(', ')}, cada um um texto de até #{TRACO_MAXIMO} letras") unless ok
  end

  def pv_ate_o_maximo
    errors.add(:pv, 'não pode passar do máximo') if pv.to_i > pv_max.to_i
  end
end
