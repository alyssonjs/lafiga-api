# frozen_string_literal: true

# O CRAFTING PESSOAL do jogo da vila (L1.12; `sobrevivencia.md` §4.10): as receitas sem oficina moram na mesma tabela das
# receitas do VTT, com duas colunas a mais:
#   - `estacao`: onde se fabrica (`nenhuma` = na mão, em qualquer lugar; as oficinas do L2.x entram como outros
#     valores). Nula nas receitas do VTT, que não são do jogo da vila;
#   - `tempo_s`: quanto leva, em segundos REAIS (a agenda converte pelo fator do mundo).
class AddEstacaoToCraftingRecipes < ActiveRecord::Migration[6.0]
  def change
    add_column :crafting_recipes, :estacao, :string
    add_column :crafting_recipes, :tempo_s, :integer
    add_index :crafting_recipes, :estacao
  end
end
