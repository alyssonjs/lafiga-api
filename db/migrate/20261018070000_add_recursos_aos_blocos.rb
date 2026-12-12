# OS RECURSOS DO MUNDO DO SERVIDOR (DD-154): o servidor semeia os coletáveis de um bloco uma vez, quando o chão do gerador
# chega (`Servidores::Recursos`). O bloco guarda a versão das regras com que foi semeado (nulo = ainda não); o mapa guarda a
# entrada (a clareira do tutorial) e a versão com que o mínimo da clareira foi posto.
class AddRecursosAosBlocos < ActiveRecord::Migration[6.0]
  def change
    add_column :mapa_blocos, :recursos_versao, :integer
    add_column :battle_maps, :recursos, :jsonb, default: {}, null: false
  end
end
