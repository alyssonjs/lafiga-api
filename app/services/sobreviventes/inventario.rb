# frozen_string_literal: true

module Sobreviventes
  # O INVENTÁRIO do sobrevivente pelo `api_index` do catálogo (L1.12): o que tem, pôr, tirar, o peso e a carga. Quem
  # chama já tem o sobrevivente travado (`with_lock`). Só gramas inteiros.
  module Inventario
    module_function

    # { api_index => quantidade }
    def quantidades(sobrevivente)
      sobrevivente.itens.joins(:item).pluck('items.api_index', :quantidade).to_h
    end

    # Põe `itens` ({ api_index => n }) no inventário. Com `minuto:`, o que estraga (`props.validade_min`) ganha a validade
    # `[n, minuto + validade_min]` (do mais velho ao mais novo); sem ele, o item entra sem prazo (o depósito, o comércio).
    # `itens` pode vir como hash sem chaves (`adiciona!(s, 'pedra' => 1)`): no Ruby 3 isso chega como `**opcoes`
    def adiciona!(sobrevivente, itens = nil, **opcoes)
      minuto = opcoes.delete(:minuto)
      itens ||= opcoes
      catalogo(itens.keys).each do |api, item|
        linha = sobrevivente.itens.find_or_initialize_by(item_id: item.id)
        n = itens.fetch(api)
        linha.quantidade = (linha.new_record? ? 0 : linha.quantidade) + n
        validade = validade_min(item)
        linha.validades = (linha.validades || []) + [[n, minuto + validade]] if minuto && validade
        linha.save!
      end
    end

    # Tira `itens` do inventário; o que acaba some da lista. Recusa se falta. O que tem validade sai do mais velho.
    def tira!(sobrevivente, itens)
      catalogo(itens.keys).each do |api, item|
        linha = sobrevivente.itens.find_by(item_id: item.id)
        n = itens.fetch(api)
        raise Coleta::Recusa, "falta #{api}" if linha.nil? || linha.quantidade < n

        restante = linha.quantidade - n
        if restante.positive?
          linha.update!(quantidade: restante, validades: sem_os_mais_velhos(linha.validades, n, restante))
        else
          linha.destroy!
        end
        Equipamento.ajusta_ao_inventario!(sobrevivente, item.id, quantidade: restante)
      end
    end

    # O que estragou até `minuto` (a validade passou: `ate_min < minuto`) some do inventário. → { api_index => n } do que sumiu
    def estraga!(sobrevivente, minuto)
      sumiu = {}
      sobrevivente.itens.includes(:item).where("sobrevivente_itens.validades <> '[]'::jsonb").each do |linha|
        vencidas, vivas = linha.validades.partition { |_, ate| ate < minuto }
        perdeu = vencidas.sum { |n, _| n }
        next if perdeu.zero?

        restante = linha.quantidade - perdeu
        sumiu[linha.item.api_index] = perdeu
        restante.positive? ? linha.update!(quantidade: restante, validades: vivas) : linha.destroy!
        Equipamento.ajusta_ao_inventario!(sobrevivente, linha.item_id, quantidade: [restante, 0].max)
      end
      sumiu
    end

    # O peso de `itens` ({ api_index => n }) em gramas, pelo catálogo (a mesma conta do `SobreviventeItem#peso_g`).
    def peso_g(itens)
      catalogo(itens.keys).sum { |api, item| ((item.weight_kg || 0) * 1000).round.to_i * itens.fetch(api) }
    end

    def para_api(sobrevivente, minuto: nil)
      estraga!(sobrevivente, minuto) if minuto
      linhas = sobrevivente.itens.includes(:item).order(:id).to_a
      { itens: linhas.map(&:para_api), peso_g: linhas.sum(&:peso_g),
        carga_max_g: Coleta.carga_max_g(sobrevivente.atributos.fetch('str'), bonus_g: Companheiro.bonus_g(sobrevivente)) }
    end

    def validade_min(item)
      item.props.is_a?(Hash) ? item.props['validade_min'] : nil
    end

    # as validades depois de tirar `n` do mais velho; as que sobram nunca somam mais que `restante` (o item sem validade
    # registrada, como o do depósito, sai primeiro da conta e fica sem prazo)
    def sem_os_mais_velhos(validades, n, restante)
      sobra = n
      vivas = []
      Array(validades).each do |q, ate|
        if sobra >= q
          sobra -= q
        else
          vivas << [q - sobra, ate]
          sobra = 0
        end
      end
      total = vivas.sum { |q, _| q }
      return vivas if total <= restante

      # mais registros que itens (saiu um sem prazo): corta os mais velhos até caber
      excesso = total - restante
      vivas.each_with_object([]) do |(q, ate), res|
        corte = [excesso, q].min
        excesso -= corte
        res << [q - corte, ate] if (q - corte).positive?
      end
    end

    # os itens do catálogo pelo api_index; o que não existe é um erro do catálogo (não semeado)
    def catalogo(apis)
      itens = Item.where(api_index: apis).index_by(&:api_index)
      faltam = apis - itens.keys
      raise ArgumentError, "fora do catálogo: #{faltam.join(', ')}" if faltam.any?

      apis.to_h { |api| [api, itens.fetch(api)] }
    end
  end
end
