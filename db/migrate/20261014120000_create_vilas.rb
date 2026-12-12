# frozen_string_literal: true

# A VILA do grupo (14/10; o lado servidor do L1.7, DD-51): uma por grupo. O relógio é o `Mundo` do mesmo grupo; o mapa é
# o `BattleMap` em blocos de cada setor. Aqui fica quem está nela (`vila_participantes`, até 5) e, a partir do L2.1, o
# estoque.
class CreateVilas < ActiveRecord::Migration[6.0]
  def change
    create_table :vilas do |t|
      t.references :group, null: false, foreign_key: true, index: { unique: true }
      t.string :nome, null: false
      t.timestamps
    end
  end
end
