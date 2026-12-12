# frozen_string_literal: true

# O ASSISTENTE DE REGRAS (03/12/2026, a A0): cada pergunta respondida pelo Claude deixa uma linha aqui.
# Serve ao limite diário por usuário (`ASSISTENTE_LIMITE_DIARIO`) e à conta de custo (os tokens de cada chamada).
# A pergunta e a resposta NÃO são guardadas: só o tamanho e o uso.
class CreateAssistenteUsos < ActiveRecord::Migration[6.0]
  def change
    create_table :assistente_usos do |t|
      t.references :user, null: false, foreign_key: true, index: false
      t.string :modelo, null: false
      t.integer :input_tokens, null: false, default: 0
      t.integer :output_tokens, null: false, default: 0
      t.integer :cache_read_tokens, null: false, default: 0
      t.integer :cache_creation_tokens, null: false, default: 0
      t.string :stop_reason
      t.integer :tamanho_da_pergunta, null: false, default: 0
      t.timestamps
    end
    add_index :assistente_usos, %i[user_id created_at]
  end
end
