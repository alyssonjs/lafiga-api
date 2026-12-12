# frozen_string_literal: true

# A casa vestida aponta para o catálogo; a quantidade e o peso continuam no inventário.
class CreateSobreviventeEquipados < ActiveRecord::Migration[6.0]
  def change
    create_table :sobrevivente_equipados do |t|
      t.references :sobrevivente, null: false, foreign_key: true
      t.references :item, null: false, foreign_key: true
      t.string :casa, null: false
      t.timestamps
    end
    add_index :sobrevivente_equipados, [:sobrevivente_id, :casa], unique: true
  end
end
