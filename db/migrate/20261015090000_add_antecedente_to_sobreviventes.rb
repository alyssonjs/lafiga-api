# frozen_string_literal: true

# O antecedente na criação do sobrevivente (L1.10; DD-112, DD-116; `design/ui/README.md` §4).
#
# - `antecedente`: o id de `config/mundo/antecedentes.json` (nulo nos sobreviventes de antes do DD-112).
# - `tracos_pessoais`: `{ personalidade, ideal, vinculo, defeito }`, os textos do jogador (opcionais). Não é o `tracos`, que
#   são os da raça.
# - `bonus_de_atributo`: `{ atributo => +n }`, o do antecedente (o 2024), já somado em `atributos`; a validação da matriz
#   o tira antes de conferir.
# - `pericias_mais_tarde`: as perícias do antecedente fora das 6 da vila (a ficha as mostra como "usadas mais tarde").
# - `ferramentas`: as proficiências de ferramenta do antecedente, já aprendidas (§4.6; a barra do RC-18 ainda não existe).
class AddAntecedenteToSobreviventes < ActiveRecord::Migration[6.0]
  def change
    add_column :sobreviventes, :antecedente, :string
    add_column :sobreviventes, :tracos_pessoais, :jsonb, null: false, default: {}
    add_column :sobreviventes, :bonus_de_atributo, :jsonb, null: false, default: {}
    add_column :sobreviventes, :pericias_mais_tarde, :jsonb, null: false, default: []
    add_column :sobreviventes, :ferramentas, :jsonb, null: false, default: []
  end
end
