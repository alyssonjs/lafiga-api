# frozen_string_literal: true

# Os PARÂMETROS DE ITEM canônicos (06/12/2026, a mesa): quando a forja do ZaraGod precisa de um efeito de item
# mágico que o motor ainda não conhece, ela grava aqui um parâmetro novo (`chave` = o `kind` do efeito) e ele passa
# a valer para as próximas criações. `campos` são as chaves do efeito que ele usa (só as que o cadastro de item
# mágico aceita). A lógica está em `ParametroDeItem` e `Assistente::CriaItem`.
class CreateParametrosDeItem < ActiveRecord::Migration[6.0]
  def change
    create_table :parametros_de_item do |t|
      t.string :chave, null: false
      t.string :nome, null: false
      t.text :descricao, null: false
      t.jsonb :campos, null: false, default: []
      t.jsonb :exemplo, null: false, default: {}
      t.string :origem, null: false, default: 'zaragod'
      t.references :user, foreign_key: true, index: false
      t.timestamps
    end
    add_index :parametros_de_item, :chave, unique: true
  end
end
