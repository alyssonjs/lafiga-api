# frozen_string_literal: true

# Quem joga numa vila (14/10; L1.7, DD-51): a conta, não o personagem. Até 5 por vila (o limite fica em
# `Vilas::Entra`, com a linha da vila travada). Só entra quem é do grupo (`Group#member?`).
class CreateVilaParticipantes < ActiveRecord::Migration[6.0]
  def change
    create_table :vila_participantes do |t|
      t.references :vila, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.timestamps
    end
    add_index :vila_participantes, [:vila_id, :user_id], unique: true
  end
end
