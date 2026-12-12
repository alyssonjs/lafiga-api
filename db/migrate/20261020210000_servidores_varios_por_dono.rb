# frozen_string_literal: true

# VÁRIOS MUNDOS POR CONTA (20/10, a mesa: "a opção de começar um novo mundo do zero"): o DD-138 era um servidor por dono;
# agora o "Novo jogo" cria outro e o antigo fica. O índice do dono deixa de ser único.
class ServidoresVariosPorDono < ActiveRecord::Migration[6.0]
  def change
    remove_index :servidores, column: :user_id, unique: true
    add_index :servidores, :user_id
  end
end
