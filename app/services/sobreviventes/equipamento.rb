# frozen_string_literal: true

module Sobreviventes
  # Uma unidade do inventário por casa. O sobrevivente é travado para serializar vestir e gastar.
  #
  # A TOCHA QUE QUEIMA (DD-186): o item com `dura_min` (a tocha de galho) só queima ACESO NA MÃO. Vestir acende: o fim da
  # chama (`queima_ate`, minuto do mundo) fica na linha vestida e a agenda marca o `tocha_apaga` nesse minuto, que gasta
  # 1 unidade e solta a mão. Tirar da mão apaga e guarda o que resta (`resto_min`, na linha do inventário): vestir de novo
  # retoma dali. A chuva forte sem abrigo apaga a tocha como o tirar (`apaga_as_da_chuva!`). `minuto:` é o do mundo.
  module Equipamento
    class Recusa < StandardError; end

    MAOS = %w[main_hand off_hand].freeze
    RECUSA_DA_CHUVA = 'a chuva forte apaga a tocha'

    module_function

    def vestir!(sobrevivente, api_index, casa, minuto: nil)
      sobrevivente.with_lock do
        casa = SheetItem.canonicalize_slot(casa)
        raise Recusa, 'essa casa não existe' unless SheetItem::ALL_SLOTS.include?(casa)
        raise Recusa, 'o sobrevivente não está de pé' unless Saude.de_pe?(sobrevivente)

        linha = sobrevivente.itens.joins(:item).includes(:item).find_by(items: { api_index: api_index.to_s })
        raise Recusa, 'o item não está na mochila' unless linha&.quantidade.to_i.positive?

        item = linha.item
        # No boneco o escudo ocupa a mão secundária; no SheetItem a casa persistida é `shield`.
        casa = 'shield' if item.kind.to_s == 'shield' && casa == 'off_hand'
        raise Recusa, 'esse item não cabe nessa casa' unless casas_do_item(linha).include?(casa)

        atual = sobrevivente.equipados.find_by(casa: casa)
        next para_api(sobrevivente) if atual&.item_id == item.id

        # Escudo e outra peça na mão secundária disputam a mesma mão.
        casas_trocadas = [casa]
        casas_trocadas << (casa == 'shield' ? 'off_hand' : 'shield') if %w[shield off_hand].include?(casa)
        trocados = sobrevivente.equipados.where(casa: casas_trocadas).to_a
        vestidos = sobrevivente.equipados.where(item_id: item.id).count
        liberados = trocados.count { |e| e.item_id == item.id }
        raise Recusa, 'não há outra unidade desse item na mochila' if vestidos - liberados >= linha.quantidade

        acende = MAOS.include?(casa) && dura_min(item)
        raise Recusa, 'o grupo ainda não tem relógio para a tocha queimar' if acende && minuto.nil?
        raise Recusa, RECUSA_DA_CHUVA if acende && chuva_forte_sem_abrigo?(sobrevivente, minuto)

        trocados.each { |e| solta!(sobrevivente, e, minuto) }
        linha.reload
        queima_ate = acende ? acende!(sobrevivente, linha, item, minuto) : nil
        sobrevivente.equipados.create!(item: item, casa: casa, queima_ate: queima_ate)
        para_api(sobrevivente)
      end
    end

    def tirar!(sobrevivente, casa, minuto: nil)
      sobrevivente.with_lock do
        casa = SheetItem.canonicalize_slot(casa)
        raise Recusa, 'essa casa não existe' unless SheetItem::ALL_SLOTS.include?(casa)
        raise Recusa, 'o sobrevivente não está de pé' unless Saude.de_pe?(sobrevivente)

        vestido = sobrevivente.equipados.find_by(casa: casa)
        vestido ||= sobrevivente.equipados.find_by(casa: 'shield') if casa == 'off_hand'
        raise Recusa, 'não há item vestido nessa casa' unless vestido

        solta!(sobrevivente, vestido, minuto)
        para_api(sobrevivente)
      end
    end

    def para_api(sobrevivente)
      sobrevivente.equipados.includes(:item).order(:id).map(&:para_api)
    end

    # A PROTEÇÃO CONTRA O FRIO do que está vestido (R7, RC-05; `props['frio']`, N faixas): a capa de pele dá +1 na faixa
    # térmica. Uma roupa por casa; vale a maior.
    def frio_do(sobrevivente)
      sobrevivente.equipados.includes(:item).map { |e| (e.item.props || {})['frio'].to_i }.max.to_i
    end

    # A CA de quem está vestido (R7): a armadura da casa `armor` dá `ca_base` + DES (a leve, como o gibão de pele, CA 11 + DES);
    # sem armadura, 10 + DES.
    def ca_do(sobrevivente)
      armadura = sobrevivente.equipados.includes(:item).find { |e| e.casa == 'armor' }
      base = (armadura&.item&.props || {})['ca_base']
      (base.is_a?(Integer) ? base : 10) + sobrevivente.modificador('dex')
    end

    # O FIM da tocha na agenda (o handler `tocha_apaga`): só se ela ainda queima com aquele `queima_ate` na mão de quem a
    # acendeu. Gasta 1 unidade do inventário, sem resto, e solta a mão. → :apagou ou :ja_mudou
    def apaga_pelo_fim!(sobrevivente_id:, queima_ate:)
      sobrevivente = Sobrevivente.lock.find_by(id: sobrevivente_id)
      return :ja_mudou unless sobrevivente

      vestido = sobrevivente.equipados.includes(:item).find_by(queima_ate: queima_ate)
      return :ja_mudou unless vestido

      queimou!(sobrevivente, vestido)
      :apagou
    end

    # A CHUVA FORTE apaga a tocha de quem da vila está sem abrigo: tira da mão guardando o que resta (como o `tirar!`).
    # → os ids dos sobreviventes que apagaram. As travas na ordem de sempre: os sobreviventes (o clima trava os blocos depois).
    def apaga_as_da_chuva!(vila, minuto:)
      vila.sobreviventes.order(:id).lock.select { |s| s.abrigo.blank? && !Saude.morto?(s) }.filter_map do |s|
        acesas = s.equipados.includes(:item).where.not(queima_ate: nil).to_a
        next if acesas.empty?

        acesas.each { |e| solta!(s, e, minuto) }
        s.id
      end
    end

    # `Inventario.tira!` chama no mesmo lugar em que a quantidade cai.
    def ajusta_ao_inventario!(sobrevivente, item_id, quantidade:)
      vestidos = sobrevivente.equipados.where(item_id: item_id).order(id: :desc).to_a
      vestidos.take([vestidos.size - quantidade, 0].max).each(&:destroy!)
    end

    # a duração da tocha em minutos de jogo (o `dura_min` do catálogo), ou nil: o item não queima
    def dura_min(item)
      n = (item.props || {})['dura_min']
      n.is_a?(Integer) && n.positive? ? n : nil
    end

    def chuva_forte_sem_abrigo?(sobrevivente, minuto)
      sobrevivente.abrigo.blank? && Termica.chuva(sobrevivente.vila.clima, minuto) == Termica::CHUVA_FORTE
    end

    # ACENDE a tocha que vai para a mão: o que resta da unidade já usada (ou a duração toda) a partir de `minuto`. Gasta o
    # resto e marca o fim na agenda. → o `queima_ate`
    def acende!(sobrevivente, linha, item, minuto)
      queima_ate = minuto + (linha.resto_min || dura_min(item))
      linha.update!(resto_min: nil)
      Mundo::Agenda::Marca.call(
        sobrevivente.vila.mundo, minuto: queima_ate, tipo: Mundo::Agenda::TochaApaga::TIPO,
        chave: "#{Mundo::Agenda::TochaApaga::TIPO}:sob-#{sobrevivente.id}:min-#{queima_ate}",
        dados: { 'sobrevivente_id' => sobrevivente.id, 'queima_ate' => queima_ate },
      )
      queima_ate
    end

    # SOLTA a casa: a tocha acesa guarda o que resta na linha do inventário (ou, se já passou do fim, queimou de vez); o
    # resto dos itens só saem da casa.
    def solta!(sobrevivente, vestido, minuto)
      return vestido.destroy! unless vestido.queima_ate

      if minuto.nil? || vestido.queima_ate <= minuto
        queimou!(sobrevivente, vestido)
      else
        linha = sobrevivente.itens.find_by(item_id: vestido.item_id)
        linha&.update!(resto_min: vestido.queima_ate - minuto)
        vestido.destroy!
      end
    end

    # A tocha acabou: a casa se solta e a unidade some do inventário, sem resto.
    def queimou!(sobrevivente, vestido)
      item_id = vestido.item_id
      api_index = vestido.item.api_index
      vestido.destroy!
      linha = sobrevivente.itens.find_by(item_id: item_id)
      return unless linha

      linha.update!(resto_min: nil)
      Inventario.tira!(sobrevivente, api_index => 1)
    end

    # O `equip_slot` declarado no catálogo é a fonte do VTT; só os pares e as mãos
    # usam as mesmas alternativas da aba. Sem declaração, dano/luz vão às mãos.
    def casas_do_item(linha)
      item = linha.item
      slot = EquipmentRules.equip_slot(linha)
      return %w[shield] if item.kind.to_s == 'shield' || slot == 'shield'
      return %w[main_hand off_hand] if slot == 'main_hand' || slot == 'weapon'
      return %w[ring_left ring_right] if %w[ring ring_left ring_right].include?(slot)
      return %w[bracelet_left bracelet_right] if %w[bracelet bracelet_left bracelet_right].include?(slot)
      return %w[belt_leg_left belt_leg_right] if %w[belt_leg belt_leg_left belt_leg_right].include?(slot)
      return [slot] if slot.present? && SheetItem::ALL_SLOTS.include?(slot)

      props = item.props || {}
      return %w[main_hand off_hand] if item.kind.to_s == 'weapon' || props['dano'].present? || props['luz_plena_m'].present?

      []
    end
  end
end
