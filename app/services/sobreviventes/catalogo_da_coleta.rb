# frozen_string_literal: true

module Sobreviventes
  # O CATÁLOGO da coleta e do crafting pessoal (L1.12): os itens de `config/mundo/coleta.json` na tabela `items`
  # (categoria `sobrevivencia`, fora do catálogo público do VTT) e as receitas sem oficina em `crafting_recipes`
  # (`craft` `sobrevivencia`, `estacao` `nenhuma` ou `fogueira`, `tempo_s`). Idempotente: semear de novo atualiza o que mudou no
  # arquivo e não duplica nada. Vale em todo ambiente (é o catálogo do jogo, não um dado de teste): a rake
  # `mundo:semear_coleta` e o `garante!` da primeira coleta.
  module CatalogoDaColeta
    module_function

    def semeia!
      c = Coleta
      Item.transaction do
        itens = c::ITENS.values.to_h { |dados| [dados['api_index'], semeia_o_item!(dados)] }
        c::RECEITAS.each_value { |receita| semeia_a_receita!(receita, itens) }
        itens
      end
    end

    # semeia só se falta alguma coisa (o servidor que subiu antes da rake). Duas primeiras chamadas ao mesmo tempo
    # disputam o índice único (`find_or_initialize_by` + `save!`): a que perde tenta de novo uma vez, e então acha o que a
    # outra gravou
    def garante!
      tentou = false
      begin
        semeia! unless completo?
      rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
        raise if tentou

        tentou = true
        retry
      end
    end

    def completo?
      Item.where(api_index: Coleta::ITENS.keys).count == Coleta::ITENS.size &&
        CraftingRecipe.pessoais.count == Coleta::RECEITAS.size
    end

    def semeia_o_item!(dados)
      item = Item.find_or_initialize_by(api_index: dados['api_index'])
      item.assign_attributes(
        name: dados['nome'], kind: dados['kind'], category: Coleta::CATEGORIA,
        weight_kg: BigDecimal(dados['peso_g']) / 1000, props: dados['props'], source: 'lafiga-vila',
      )
      item.save! if item.changed?
      item
    end

    def semeia_a_receita!(dados, itens)
      receita = CraftingRecipe.find_or_initialize_by(result_item_id: itens.fetch(dados['item']).id)
      receita.assign_attributes(craft: CraftingRecipe::CRAFT_DA_SOBREVIVENCIA, estacao: dados.fetch('estacao', Coleta::ESTACAO),
                                tempo_s: dados['tempo_s'], source: 'lafiga-vila')
      receita.save!
      linhas = ingredientes(dados, itens)
      return receita if linhas == receita.ingredients.reload.map { |i| linha_de(i) }

      receita.ingredients.destroy_all
      linhas.each { |l| receita.ingredients.create!(l) }
      receita
    end

    # `entra` sem grupo; cada alternativa de `uma_de` no grupo 1 (uma só, um item por alternativa)
    def ingredientes(dados, itens)
      fixos = dados.fetch('entra', {}).map { |api, n| [api, n, nil] }
      alternativas = dados.fetch('uma_de', []).map do |opcao|
        raise ArgumentError, "#{dados['item']}: cada alternativa de uma_de tem um item só" unless opcao.size == 1

        [*opcao.first, 1]
      end
      (fixos + alternativas).each_with_index.map do |(api, n, grupo), i|
        { ingredient_item_id: itens.fetch(api).id, quantity: BigDecimal(n), unit: 'un', alternative_group: grupo,
          position: i }
      end
    end

    def linha_de(ing)
      { ingredient_item_id: ing.ingredient_item_id, quantity: ing.quantity, unit: ing.unit,
        alternative_group: ing.alternative_group, position: ing.position }
    end

    # A receita do banco no formato do `coleta.json` (`entra`, `uma_de`), para `Coleta.fabrica`.
    def como_regra(receita)
      fixos = receita.ingredients.reject(&:alternative_group)
      alternativas = receita.ingredients.select(&:alternative_group)
      regra = { 'item' => receita.result_item.api_index, 'tempo_s' => receita.tempo_s,
                'estacao' => receita.estacao, 'entra' => fixos.to_h { |i| [i.ingredient_item.api_index, i.quantity.to_i] } }
      regra['uma_de'] = alternativas.map { |i| { i.ingredient_item.api_index => i.quantity.to_i } } if alternativas.any?
      teste = Coleta::RECEITAS.dig(regra['item'], 'teste') # o d20 do ofício (curtir, defumar): o front mostra a CD e a ferramenta
      regra['teste'] = teste if teste
      regra
    end
  end
end
