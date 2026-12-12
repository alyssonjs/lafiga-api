# frozen_string_literal: true

class AddPrimeiraNoiteToSobreviventes < ActiveRecord::Migration[6.0]
  def change
    add_column :sobreviventes, :tutorial, :jsonb, default: {}, null: false
    add_column :sobreviventes, :ultima_ausencia, :jsonb
    add_column :sobreviventes, :manha_vista_dia, :integer

    create_table :vila_telemetria do |t|
      t.references :vila, null: false, foreign_key: true
      t.references :sobrevivente, null: false, foreign_key: true
      t.string :evento, null: false
      t.string :passo
      t.bigint :minuto, null: false
      t.integer :t_real_s, null: false
      t.integer :online, null: false
      t.string :modo, null: false
      t.jsonb :dados, default: {}, null: false
      t.datetime :criado_em, null: false
    end
    add_index :vila_telemetria, [:vila_id, :evento]
    add_index :vila_telemetria, [:sobrevivente_id, :criado_em]
  end
end
