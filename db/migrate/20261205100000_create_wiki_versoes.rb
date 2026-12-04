# frozen_string_literal: true

# O HISTÓRICO DA WIKI (05/12/2026, a mesa): cada seção ou página que o ZaraGod cria ou edita (o "Confirmar" do chat)
# guarda o retrato de ANTES e de DEPOIS, para o "Desfazer". `antes` é nulo numa criação; `desfeita_em` marca a versão
# já desfeita. A lógica está em `Assistente::WikiDoMestre`.
class CreateWikiVersoes < ActiveRecord::Migration[6.0]
  def change
    create_table :wiki_versoes do |t|
      t.references :user, null: false, foreign_key: true, index: false
      t.string :alvo, null: false
      t.string :acao, null: false
      t.string :secao, null: false
      t.string :slug
      t.string :resumo, null: false
      t.jsonb :antes
      t.jsonb :depois, null: false
      t.string :origem, null: false, default: 'zaragod'
      t.datetime :desfeita_em
      t.timestamps
    end
    add_index :wiki_versoes, %i[secao slug id]
    add_index :wiki_versoes, :created_at
  end
end
