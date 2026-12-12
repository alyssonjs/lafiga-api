# O RELÓGIO DO SERVIDOR (DD-149): o `Mundo` (a âncora do relógio) passa a ser também do `Servidor` (DD-138), não só do grupo
# antigo. Um mundo é de um grupo OU de um servidor. Os servidores que já existem ganham o relógio agora, no dia 180 às 12:00.
class AddServidorToMundos < ActiveRecord::Migration[6.0]
  # o dia 180 (o 61 do verão) às 12:00: o começo de todo servidor
  MINUTO_INICIAL = (180 * 1440) + (12 * 60)

  def up
    change_column_null :mundos, :group_id, true
    add_reference :mundos, :servidor, foreign_key: { to_table: :servidores }, index: { unique: true }
    add_check_constraint_sql
    execute <<~SQL.squish
      INSERT INTO mundos (servidor_id, epoca_em, minuto_na_epoca, fator, created_at, updated_at)
      SELECT id, NOW(), #{MINUTO_INICIAL}, 40, NOW(), NOW() FROM servidores
      WHERE id NOT IN (SELECT servidor_id FROM mundos WHERE servidor_id IS NOT NULL)
    SQL
  end

  def down
    execute 'DELETE FROM mundos WHERE servidor_id IS NOT NULL'
    execute 'ALTER TABLE mundos DROP CONSTRAINT mundos_de_um_dono'
    remove_reference :mundos, :servidor, foreign_key: { to_table: :servidores }, index: { unique: true }
    change_column_null :mundos, :group_id, false
  end

  private

  # exatamente um dono: o grupo ou o servidor (o Rails 6.0 não tem `add_check_constraint`)
  def add_check_constraint_sql
    execute 'ALTER TABLE mundos ADD CONSTRAINT mundos_de_um_dono CHECK ((group_id IS NULL) <> (servidor_id IS NULL))'
  end
end
