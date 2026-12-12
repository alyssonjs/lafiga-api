# frozen_string_literal: true

# Receita de fabricação de um item. Ver a migration para o porquê da forma.
class CraftingRecipe < ApplicationRecord
  # Ofícios. `alchemy` é o que a planilha de poções povoa; os outros já existem
  # no vocabulário porque a estrutura é a mesma e o NPC ferreiro vai usá-los.
  # `sobrevivencia` (L1.12): o crafting pessoal do jogo da vila, que não aparece no VTT
  CRAFT_DA_SOBREVIVENCIA = 'sobrevivencia'
  CRAFTS = (%w[alchemy herbalism forge cooking enchanting] + [CRAFT_DA_SOBREVIVENCIA]).freeze
  # Onde se fabrica, no jogo da vila: `nenhuma` = na mão; `fogueira` = perto do fogo aceso; `bancada` = perto da bancada
  # de trabalho (DD-186); `carpintaria` = perto da carpintaria posta na vila, com o Tomé (R7). O VTT fica com nil.
  ESTACOES = %w[nenhuma fogueira bancada carpintaria varal_de_curtir].freeze
  # Reagentes sem custo do manual: aplicados pelo artesão, não comprados.
  PROCESSES = ['Calor', 'Luz', 'Escuro', 'Frio', 'Eletricidade', 'Água',
               'Ativador', 'Solvente', 'Neutralizante'].freeze

  belongs_to :result_item, class_name: 'Item'
  has_many :ingredients, -> { order(:position, :id) },
           class_name: 'CraftingRecipeIngredient', dependent: :destroy
  accepts_nested_attributes_for :ingredients, allow_destroy: true
  # Quem conhece a receita some com ela; a criação concluída fica no histórico
  # da ficha pelo nome (a FK vira nula no banco).
  has_many :sheet_known_recipes, dependent: :destroy
  has_many :sheet_crafts, dependent: :nullify

  validates :craft, presence: true, inclusion: { in: CRAFTS }
  validates :dc, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :days, :craft_cost_gp, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :estacao, inclusion: { in: ESTACOES }, allow_nil: true
  validates :tempo_s, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true

  scope :for_craft, ->(c) { where(craft: c) }
  # as receitas pessoais da vila, na mão ou perto da fogueira
  scope :pessoais, -> { where(craft: CRAFT_DA_SOBREVIVENCIA, estacao: ESTACOES) }

  # Ingredientes que o artesão precisa TER, um por grupo de alternativa. Um
  # grupo ("Fungo ou Componente Ácido") conta uma vez só — somar os dois
  # cobraria do jogador um material que a receita nem exige.
  def required_ingredients
    obrigatorios, grupos_vistos = [], Set.new
    ingredients.each do |ing|
      g = ing.alternative_group
      if g.nil?
        obrigatorios << ing
      elsif grupos_vistos.add?(g)
        obrigatorios << ing
      end
    end
    obrigatorios
  end

  # Alternativas agrupadas: { 1 => [ing_a, ing_b] }. O front oferece a escolha.
  def alternatives
    ingredients.reject { |i| i.alternative_group.nil? }.group_by(&:alternative_group)
  end
end
