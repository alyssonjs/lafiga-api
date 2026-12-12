# frozen_string_literal: true

# A EDIÇÃO do sobrevivente (`design/ui/06-edicao-do-personagem.md` §1): o nome muda UMA vez, nos 7 primeiros dias reais
# depois da criação. `nome_mudado_em` marca a troca usada (nil = ainda pode, dentro da janela).
class AddNomeMudadoEmToSobreviventes < ActiveRecord::Migration[6.0]
  def change
    add_column :sobreviventes, :nome_mudado_em, :datetime
  end
end
