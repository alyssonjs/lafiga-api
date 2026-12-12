# frozen_string_literal: true

# A CLASSE do sobrevivente (R6, DD-188): uma das 3 de `config/mundo/classes.json`, escolhida uma vez depois da 1ª defesa da
# vila. `pericias_da_classe` são as da lista da classe (separadas das `pericias` da criação, que a validação da lista da vila
# guarda); `estilo_de_luta` é o do guerreiro; `folego_gasto` é o Retomar o Fôlego usado desde o último descanso (curto ou
# longo) e `folego_usos` a conta total, para a chave da rolagem. Sem classe (nil) tudo segue como antes.
class AddClasseToSobreviventes < ActiveRecord::Migration[6.0]
  def change
    add_column :sobreviventes, :classe, :string
    add_column :sobreviventes, :pericias_da_classe, :jsonb, null: false, default: []
    add_column :sobreviventes, :estilo_de_luta, :string
    add_column :sobreviventes, :folego_gasto, :boolean, null: false, default: false
    add_column :sobreviventes, :folego_usos, :integer, null: false, default: 0
  end
end
