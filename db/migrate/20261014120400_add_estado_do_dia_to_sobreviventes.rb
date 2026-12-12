# frozen_string_literal: true

# O que o §12 do `sobrevivencia.md` não listava e o L1.11 e o L1.14 precisam (14/10), para nenhum dos dois mexer no
# esquema:
#   - `comida_g_hoje`: o que comeu desde a última virada, em gramas (a ração inteira são 500 g; a virada lê e zera);
#   - `batimento_em`: o último sinal do jogador online, em hora REAL (o offline nunca cobra, §7);
#   - `sucessos_contra_a_morte` / `falhas_contra_a_morte`: os testes a 0 PV (§4.7, o molde do L4.7);
#   - `estabilizado_em`: o minuto de jogo em que estabilizou (3 sucessos ou Medicina CD 10).
class AddEstadoDoDiaToSobreviventes < ActiveRecord::Migration[6.0]
  def change
    add_column :sobreviventes, :comida_g_hoje, :integer, null: false, default: 0
    add_column :sobreviventes, :batimento_em, :datetime
    add_column :sobreviventes, :sucessos_contra_a_morte, :integer, null: false, default: 0
    add_column :sobreviventes, :falhas_contra_a_morte, :integer, null: false, default: 0
    add_column :sobreviventes, :estabilizado_em, :bigint
  end
end
