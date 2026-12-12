# frozen_string_literal: true

# A FOGUEIRA SALVA (doc 54 S5a): o ponto de volta do sobrevivente, no formato da `posicao`
# (`battle_map_id`, `col`, `lin`, `minuto`, mais o `objeto_id` da fogueira). Nula = nunca salvou.
class AddFogueiraSalvaToSobreviventes < ActiveRecord::Migration[6.0]
  def change
    add_column :sobreviventes, :fogueira_salva, :jsonb
  end
end
