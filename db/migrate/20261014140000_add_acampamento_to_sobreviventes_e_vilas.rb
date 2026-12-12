# frozen_string_literal: true

# A fogueira e o abrigo (L1.13): onde o sobrevivente está e em que abrigo, e o clima da vila.
#
# - `sobreviventes.posicao`: `{ battle_map_id, col, lin, minuto }`, a célula que o cliente informou (a luz plena da
#   fogueira se mede dela; a conferência do movimento é do L1.8).
# - `sobreviventes.abrigo`: `{ battle_map_id, bc, bl, objeto_id }`, o alpendre em que ele está (nulo: ao relento).
# - `vilas.clima`: `{ chuva, vento_forte, desde, ate }`, o que o evento `clima` da agenda aplicou (vazio: tempo firme).
class AddAcampamentoToSobreviventesEVilas < ActiveRecord::Migration[6.0]
  def change
    add_column :sobreviventes, :posicao, :jsonb
    add_column :sobreviventes, :abrigo, :jsonb
    add_column :vilas, :clima, :jsonb, null: false, default: {}
  end
end
