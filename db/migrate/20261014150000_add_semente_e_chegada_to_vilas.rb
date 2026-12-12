# frozen_string_literal: true

# O clima pela semente (L1.9): a semente da vila e o dia em que ela chegou.
#
# - `vilas.semente`: a semente do clima (e, no L1.3, a do mundo gerado). Nula, a vila não tem clima pela semente: só o
#   da rota de dev e o dos testes. Até o L1.3 sortear uma por vila, todas usam a do mapa do protótipo (11); as que já
#   existem a recebem aqui.
# - `vilas.dia_da_chegada`: o dia do clima (das 4h às 4h) da chegada, gravado na primeira vez que o clima se marca; é o
#   dia da primeira noite fria e com chuva (DD-12).
class AddSementeEChegadaToVilas < ActiveRecord::Migration[6.0]
  def up
    add_column :vilas, :semente, :integer
    add_column :vilas, :dia_da_chegada, :integer
    execute 'UPDATE vilas SET semente = 11'
  end

  def down
    remove_column :vilas, :dia_da_chegada
    remove_column :vilas, :semente
  end
end
