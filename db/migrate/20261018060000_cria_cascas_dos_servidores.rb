# A CASCA DOS SERVIDORES QUE JÁ EXISTIAM (o passo 2c, DD-152): o servidor novo nasce com o seu `BattleMap` em blocos
# (`Servidores::Cria`, DD-151); os de antes ganham o dele agora, como ganharam o relógio no DD-149. Assim a lista dos
# servidores já traz o `mapa_em_blocos_id` e o `/jogo/mundo` tem onde gravar a coleta e a fogueira desde a 1ª abertura.
class CriaCascasDosServidores < ActiveRecord::Migration[6.0]
  # o tamanho de Argoba (`Servidores::Casca`)
  LADO_DO_MUNDO = 1000

  def up
    execute <<~SQL.squish
      INSERT INTO battle_maps (servidor_id, user_id, name, map_kind, armazenamento, width, height, semente, created_at, updated_at)
      SELECT id, user_id, LEFT(nome, 80), 'vila', 'blocos', #{LADO_DO_MUNDO}, #{LADO_DO_MUNDO}, semente, NOW(), NOW()
      FROM servidores WHERE id NOT IN (SELECT servidor_id FROM battle_maps WHERE servidor_id IS NOT NULL)
    SQL
  end

  def down
    # as cascas ficam: as do `Cria` e as desta migração são iguais, e apagar uma levaria os blocos de quem já jogou
  end
end
