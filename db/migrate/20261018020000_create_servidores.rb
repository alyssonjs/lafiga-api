# O SERVIDOR do jogo (DD-138): quem cria é o dono; os outros entram pelo código, até 5 contas com o dono. O mapa do mundo
# (a semente + as edições do `/jogo/mundo`) é um só por servidor, gravado por quem está nele.
class CreateServidores < ActiveRecord::Migration[6.0]
  def change
    create_table :servidores do |t|
      t.references :user, null: false, foreign_key: true, index: { unique: true }
      t.string :nome, null: false
      t.string :codigo, null: false
      t.bigint :semente, null: false
      t.timestamps
    end
    add_index :servidores, :codigo, unique: true

    create_table :servidor_participantes do |t|
      t.references :servidor, null: false, foreign_key: { to_table: :servidores }
      t.references :user, null: false, foreign_key: true
      t.timestamps
    end
    add_index :servidor_participantes, [:servidor_id, :user_id], unique: true

    create_table :servidor_mapas do |t|
      t.references :servidor, null: false, foreign_key: { to_table: :servidores }, index: { unique: true }
      t.jsonb :document, null: false, default: {}
      t.integer :revision, null: false, default: 0
      t.timestamps
    end
  end
end
