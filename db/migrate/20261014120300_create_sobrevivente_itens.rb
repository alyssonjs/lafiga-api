# frozen_string_literal: true

# O INVENTÁRIO do sobrevivente (14/10; L1.10, `sobrevivencia.md` §12): o item do catálogo (`items`) e a quantidade, uma
# linha por item. O peso sai do `items.weight_kg` (em gramas inteiros, `Sobrevivente#peso_g`). A pilha da fogueira é da
# vila (DD-08, L2.1); isto é a reserva pessoal.
class CreateSobreviventeItens < ActiveRecord::Migration[6.0]
  def change
    create_table :sobrevivente_itens do |t|
      t.references :sobrevivente, null: false, foreign_key: true
      t.references :item, null: false, foreign_key: true
      t.integer :quantidade, null: false, default: 1
      t.timestamps
    end
    add_index :sobrevivente_itens, [:sobrevivente_id, :item_id], unique: true
  end
end
