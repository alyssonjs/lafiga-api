# A CASCA DO SERVIDOR (DD-150, o passo 2b): o mundo do servidor ganha o seu `BattleMap` em blocos, onde moram os
# coletáveis e as peças do acampamento (a fogueira), como o mapa da vila do grupo. Um por servidor; os blocos nascem
# vazios quando alguém põe algo neles (`BattleMap#garante_blocos!`).
class AddServidorToBattleMaps < ActiveRecord::Migration[6.0]
  def change
    add_reference :battle_maps, :servidor, foreign_key: { to_table: :servidores }, index: { unique: true }
  end
end
