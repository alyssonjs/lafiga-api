class CreateWorldEdits < ActiveRecord::Migration[6.0]
  def change
    create_table :world_edits do |t|
      t.references :user, null: false, foreign_key: true
      t.bigint :seed, null: false
      t.jsonb :document, null: false, default: {}
      t.integer :revision, null: false, default: 0
      t.timestamps
    end
    add_index :world_edits, [:user_id, :seed], unique: true
  end
end
