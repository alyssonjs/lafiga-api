# frozen_string_literal: true

# O ZARAGOD EDITÁVEL (03/12/2026): a personalidade do assistente mora no banco (uma linha só), para o admin ajustar
# o jeito dele sem mexer no código. Os limites de segurança continuam fixos no código (`Assistente::Persona`).
# O `tipo` do uso separa o chat ('chat') da ajuda na escrita da wiki ('wiki'), cada um com o seu limite diário.
class CreateAssistenteConfiguracoes < ActiveRecord::Migration[6.0]
  def change
    create_table :assistente_configuracoes do |t|
      t.text :personalidade
      t.references :updated_by, foreign_key: { to_table: :users }, index: false
      t.timestamps
    end

    add_column :assistente_usos, :tipo, :string, null: false, default: 'chat'
    add_index :assistente_usos, %i[user_id tipo created_at]
  end
end
