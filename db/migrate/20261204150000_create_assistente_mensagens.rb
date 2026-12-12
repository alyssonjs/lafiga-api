# frozen_string_literal: true

# A CONVERSA GUARDADA (04/12/2026, a mesa): o chat do ZaraGod fica salvo por usuário. O front puxa as últimas 20 e
# mais 20 a cada rolagem para cima; passando de 500 mensagens, as mais antigas são expurgadas
# (`AssistenteMensagem::GUARDADAS`). A fala do ZaraGod guarda a `assinatura`, para voltar ao histórico da API.
class CreateAssistenteMensagens < ActiveRecord::Migration[6.0]
  def change
    create_table :assistente_mensagens do |t|
      t.references :user, null: false, foreign_key: true, index: false
      t.string :role, null: false
      t.text :content, null: false
      t.string :assinatura
      t.timestamps
    end
    add_index :assistente_mensagens, %i[user_id id]
  end
end
