# frozen_string_literal: true

# A TOCHA QUE QUEIMA (DD-186): o fim da chama (`queima_ate`, minuto do mundo) mora no item vestido; o que sobra da unidade
# já usada (`resto_min`, minutos de jogo) mora na linha do inventário, para a tocha tirada da mão não voltar nova.
class AddQueimaATocha < ActiveRecord::Migration[6.0]
  def change
    add_column :sobrevivente_equipados, :queima_ate, :bigint
    add_column :sobrevivente_itens, :resto_min, :integer
  end
end
