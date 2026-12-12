# A VILA DO SERVIDOR (o resto do DD-138): a `Vila` (e com ela o sobrevivente, as necessidades, a coleta, o acampamento, o
# clima e a saúde) passa a ser também do `Servidor`, não só do grupo antigo. Uma vila é de um grupo OU de um servidor. A
# vila do servidor nasce na primeira entrada, como a do grupo (`Vilas::Entra`): nada a preencher agora.
class AddServidorToVilas < ActiveRecord::Migration[6.0]
  def up
    change_column_null :vilas, :group_id, true
    add_reference :vilas, :servidor, foreign_key: { to_table: :servidores }, index: { unique: true }
    # exatamente um dono: o grupo ou o servidor (o Rails 6.0 não tem `add_check_constraint`)
    execute 'ALTER TABLE vilas ADD CONSTRAINT vilas_de_um_dono CHECK ((group_id IS NULL) <> (servidor_id IS NULL))'
  end

  def down
    execute 'DELETE FROM vilas WHERE servidor_id IS NOT NULL'
    execute 'ALTER TABLE vilas DROP CONSTRAINT vilas_de_um_dono'
    remove_reference :vilas, :servidor, foreign_key: { to_table: :servidores }, index: { unique: true }
    change_column_null :vilas, :group_id, false
  end
end
