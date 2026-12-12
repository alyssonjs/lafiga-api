# frozen_string_literal: true

# A validade do que estraga (doc 52 C4): `[[n, ate_min], ...]`, do mais velho ao mais novo; a carne crua some depois de
# `props.validade_min` minutos de jogo no inventário.
class AddValidadesToSobreviventeItens < ActiveRecord::Migration[6.0]
  def change
    add_column :sobrevivente_itens, :validades, :jsonb, null: false, default: []
  end
end
