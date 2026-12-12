# frozen_string_literal: true

module Sobreviventes
  # Os três lobos da toca. O mapa serializa a saída e cada tique; o bicho vivo e a carcaça moram no bloco.
  module Matilha
    module_function

    REGRA = Caca::ESPECIES.fetch('lobo')
    QUANTOS = 3

    def tique!(agora:)
      mapas = BattleMap.where(armazenamento: 'blocos').where("recursos ? 'toca'").pluck(:id)
      return 0 if mapas.empty?

      online = Sobrevivente.where(batimento_em: (agora - Saude::JANELA_ONLINE_S.seconds)..agora)
                           .where('pv > 0').where('protegido_ate IS NULL OR protegido_ate <= ?', agora)
                           .where("posicao ->> 'battle_map_id' IN (?)", mapas.map(&:to_s))
                           .pluck(Arel.sql("(posicao ->> 'battle_map_id')::integer")).uniq
      fora = MapaBloco.where(battle_map_id: mapas)
                      .where('objetos @> ?::jsonb', [{ tipo: MapaBloco::BICHO, especie: 'lobo', estado: 'vivo' }].to_json)
                      .distinct.pluck(:battle_map_id)
      (online + fora).uniq.sum do |id|
        tique_no_mapa!(BattleMap.find(id), agora: agora).size
      rescue StandardError => e
        Rails.logger.error("[matilha] o mapa #{id} falhou: #{e.class}: #{e.message}")
        0
      end
    end

    def tique_no_mapa!(mapa, agora:, forcar: false)
      BattleMap.transaction do
        vila = mapa.servidor&.vila || mapa.group&.vila
        mundo = vila&.mundo
        next [] unless mundo

        # A caça trava o sobrevivente antes do bloco; a matilha mantém a mesma ordem.
        vila.sobreviventes.order(:id).lock.load
        mapa.lock!
        toca = mapa.recursos['toca']
        next [] unless toca

        minuto = mundo.minuto_em(agora)
        hora = Mundo::Relogio.momento(minuto)[:hora]
        alvos = alvos_do_mapa(vila, mapa, minuto, agora)
        luz = luz_do_mapa(mapa, vila, minuto)

        # Cada lobo relê o seu bloco: o anterior pode ter entrado nele ao mudar de bloco no mesmo tique.
        dia = !forcar && hora >= 5 && hora < 20
        sai!(mapa, minuto: minuto, luz: luz) if !dia && alvos.any? && (!forcar || lobos_do_mapa(mapa).empty?)
        lobos_do_mapa(mapa).map { |_, l| l['id'] }.each do |id|
          bloco, lobo = lobos_do_mapa(mapa).find { |_, l| l['id'] == id }
          next unless lobo && lobo['estado'] == 'vivo'

          # Às 5h a toca recolhe sem marcar a noite: a da tarde é outra noite.
          next volta!(mapa, bloco, lobo, minuto, marca: false) if dia
          next if lobo['tique_em'] == (agora.to_f / 5).floor

          age!(mapa, bloco, lobo, alvos, mundo, minuto, agora, luz)
        end
        lobos_do_mapa(mapa).map(&:last)
      end
    end

    # A rota de ensaio ignora a hora e a primeira noite; escolhe células livres perto do ponto pedido.
    def solta!(mapa, col:, lin:, agora:)
      raise Caca::Recusa, 'fora do mapa' unless col.between?(0, mapa.width - 1) && lin.between?(0, mapa.height - 1)

      BattleMap.transaction do
        mapa.lock!
        Servidores::Recursos.semeia_a_toca!(mapa) unless mapa.recursos['toca']
        mapa.update!(recursos: mapa.recursos.merge('toca' => { 'col' => col, 'lin' => lin })) unless mapa.recursos['toca']
        vila = mapa.servidor&.vila || mapa.group&.vila
        minuto = vila&.mundo&.minuto_em(agora).to_i
        sai!(mapa, minuto: minuto, centro: { 'col' => col, 'lin' => lin }, forcar: true,
                   luz: luz_do_mapa(mapa, vila, minuto))
        lobos_do_mapa(mapa).map(&:last)
      end
    end

    def sai!(mapa, minuto:, luz:, centro: mapa.recursos['toca'], forcar: false)
      return [] unless centro

      presentes = lobos_do_mapa(mapa).map { |_, l| l['id'] }
      ausentes = mapa.recursos.fetch('matilha_ausentes', [])
      recolhidos = mapa.recursos.fetch('matilha_recolhidos', {})
      noite = noite_de(minuto)
      pendentes = (1..QUANTOS).reject do |n|
        id = "bicho-lobo-#{n}-#{mapa.id}"
        presentes.include?(id) || ausentes.include?(id) || (!forcar && recolhidos[id].to_i > noite)
      end
      return [] if pendentes.empty?

      mapa.garante_blocos!(Servidores::Recursos.blocos_do_raio(mapa, centro['col'], centro['lin'], 12)) if forcar
      candidatos = blocos_perto(mapa, centro['col'], centro['lin'], 12)
      grades = candidatos.to_h { |b| [b, Servidores::Recursos.grades(b)] }
      celulas = candidatos.flat_map do |b|
        Servidores::Recursos.celulas(b).filter_map do |c|
          distancia = Caca.distancia(c.col, c.lin, centro['col'], centro['lin'])
          [b, c] if (forcar ? distancia == 12 : distancia <= 12) &&
                    !luz.call(c.col, c.lin) && Servidores::Recursos.livre?(b, grades.fetch(b), c)
        end
      end.sort_by { |_, c| [Caca.distancia(c.col, c.lin, centro['col'], centro['lin']), c.lin, c.col] }
      novos = []
      pendentes.each do |n|
        id = "bicho-lobo-#{n}-#{mapa.id}"
        escolhido = celulas.shift
        break unless escolhido

        bloco, celula = escolhido
        lobo = CacaNoMundo.novo_bicho('lobo', celula.col, celula.lin).merge(
          'id' => id, 'casa_col' => mapa.recursos.dig('toca', 'col'), 'casa_lin' => mapa.recursos.dig('toca', 'lin'),
        )
        CacaNoMundo.grava!(bloco, bloco.objetos + [lobo], nil)
        novos << lobo
      end
      novos
    end

    def volta!(mapa, bloco, lobo, minuto, marca: true)
      CacaNoMundo.grava!(bloco, bloco.objetos.reject { |o| o['id'] == lobo['id'] }, nil)
      return unless marca

      recolhidos = mapa.recursos.fetch('matilha_recolhidos', {}).merge(lobo['id'] => noite_de(minuto) + 1)
      mapa.update!(recursos: mapa.recursos.merge('matilha_recolhidos' => recolhidos))
    end

    def marca_esfolado!(mapa, id)
      mapa.with_lock do
        ausentes = (mapa.recursos.fetch('matilha_ausentes', []) + [id]).uniq
        mapa.update!(recursos: mapa.recursos.merge('matilha_ausentes' => ausentes))
      end
    end

    def devolve!(mapa, id, minuto: nil)
      mapa.with_lock do
        ausentes = mapa.recursos.fetch('matilha_ausentes', [])
        return :ja_estava unless ausentes.include?(id)

        recursos = mapa.recursos.merge('matilha_ausentes' => ausentes - [id])
        if minuto
          hora = minuto % Mundo::Relogio::MINUTOS_NO_DIA
          recolhidos = recursos.fetch('matilha_recolhidos', {})
          recolhidos[id] = noite_de(minuto) + (hora >= 1200 || hora < 300 ? 1 : 0)
          recursos['matilha_recolhidos'] = recolhidos
        end
        mapa.update!(recursos: recursos)
        :voltou
      end
    end

    def age!(mapa, bloco, lobo, alvos, mundo, minuto, agora, luz)
      toca = mapa.recursos.fetch('toca')
      if lobo['pv'] * 100 <= REGRA.fetch('pv') * REGRA.fetch('fuga_pv_pct')
        anda!(mapa, bloco, lobo, toca, minuto, agora, luz, voltando: true)
        return
      end

      perto = alvos.select do |s|
        Saude.de_pe?(s) && Caca.distancia(lobo['col'], lobo['lin'], s.posicao['col'], s.posicao['lin']) <= REGRA['faro_cel']
      end
      adjacente = perto.reject { |s| luz.call(s.posicao['col'], s.posicao['lin']) }
                      .select { |s| Caca.distancia(lobo['col'], lobo['lin'], s.posicao['col'], s.posicao['lin']) <= 1 }
                      .min_by(&:id)
      return morde!(bloco, lobo, adjacente, mundo, minuto, agora) if adjacente

      alvo = perto.reject { |s| luz.call(s.posicao['col'], s.posicao['lin']) }
                  .min_by { |s| [Caca.distancia(lobo['col'], lobo['lin'], s.posicao['col'], s.posicao['lin']), s.id] }
      alvo ||= perto.min_by { |s| [Caca.distancia(lobo['col'], lobo['lin'], s.posicao['col'], s.posicao['lin']), s.id] }
      if alvo
        anda!(mapa, bloco, lobo, alvo.posicao, minuto, agora, luz, parar_ao_lado: true)
      else
        anda!(mapa, bloco, lobo, toca, minuto, agora, luz, voltando: true)
      end
    end

    def morde!(bloco, lobo, alvo, mundo, minuto, agora)
      chave = "matilha:#{bloco.battle_map_id}:#{lobo['id']}:t-#{(agora.to_f / 5).floor}"
      return if Dados::Rolagem.exists?(chave: chave)

      ca = Equipamento.ca_do(alvo)
      contexto = { 'mundo_id' => mundo.id, 'sobrevivente_id' => alvo.id, 'mapa_id' => bloco.battle_map_id,
                   'objeto_id' => lobo['id'], 'causa' => 'matilha', 'minuto' => minuto }
      teste = Dados::Teste.call(chave: chave, situacional: REGRA.dig('mordida', 'ataque'), cd: ca,
                               fonte: :hmac, contexto: contexto)
      natural = teste.detalhe.fetch('natural')
      acertou = natural == 20 || (natural != 1 && teste.total >= ca)
      critico = natural == 20
      dano = if acertou
               expressao = critico ? '4d4+2' : REGRA.dig('mordida', 'dano')
               Dados::Rola.call(expressao: expressao, chave: "#{chave}:dano", fonte: :hmac, contexto: contexto).total
             else 0
             end
      desfecho = acertou ? Saude.sofre_dano!(alvo, dano: dano, minuto: minuto, mundo: mundo, critico: critico)['desfecho'] : 'nada'
      mordida = { 'alvo' => alvo.id, 'acertou' => acertou, 'critico' => critico, 'natural' => natural,
                  'total' => teste.total, 'ca' => ca, 'dano' => dano, 'desfecho' => desfecho,
                  'rolagem_id' => teste.id, 'chave' => chave, 'em_ms' => Mundo::Relogio.ms(agora) }
      CacaNoMundo.grava!(bloco, CacaNoMundo.troca(bloco.objetos, lobo.merge('mordida' => mordida,
                                                                        'tique_em' => (agora.to_f / 5).floor)), nil)
    end

    def anda!(mapa, bloco, lobo, destino, minuto, agora, luz, parar_ao_lado: false, voltando: false)
      col, lin = lobo.values_at('col', 'lin')
      inicio = [col, lin]
      atual = bloco
      REGRA.fetch('passo_cel').times do
        distancia = Caca.distancia(col, lin, destino['col'], destino['lin'])
        if voltando && distancia <= 1
          volta!(mapa, atual, lobo, minuto)
          return
        end
        break if parar_ao_lado && distancia <= 1

        vizinhos = blocos_perto(mapa, col, lin, 1)
        grades = vizinhos.to_h { |b| [b, Servidores::Recursos.grades(b)] }
        passos = (-1..1).flat_map { |dy| (-1..1).map { |dx| [col + dx, lin + dy] } }
        escolhido = passos.filter_map do |x, y|
          next if x == col && y == lin
          next if luz.call(x, y)
          next if parar_ao_lado && x == destino['col'] && y == destino['lin']
          b = vizinhos.find { |item| item.tem_a_celula?(x, y) }
          next unless b && Caca.distancia(x, y, destino['col'], destino['lin']) < distancia
          next unless Servidores::Recursos.livre?(b, grades.fetch(b), Servidores::Recursos::Celula.new(x, y, nil))

          [b, x, y]
        end.min_by { |_, x, y| [Caca.distancia(x, y, destino['col'], destino['lin']), y, x] }
        break unless escolhido

        novo_bloco, col, lin = escolhido
        if novo_bloco.id != atual.id
          CacaNoMundo.grava!(atual, atual.objetos.reject { |o| o['id'] == lobo['id'] }, nil)
          atual = novo_bloco
          CacaNoMundo.grava!(atual, atual.objetos + [lobo.merge('col' => col, 'lin' => lin)], nil)
        end
      end
      if [col, lin] == inicio
        CacaNoMundo.grava!(atual, CacaNoMundo.troca(atual.objetos,
                                                   lobo.merge('tique_em' => (agora.to_f / 5).floor)), nil)
        return
      end

      virado = (col - inicio[0]).abs >= (lin - inicio[1]).abs ? (col > inicio[0] ? 'l' : 'o') : (lin > inicio[1] ? 's' : 'n')
      novo = lobo.merge('col' => col, 'lin' => lin, 'virado' => virado, 'fugiu_em' => minuto,
                       'tique_em' => (agora.to_f / 5).floor)
      CacaNoMundo.grava!(atual, CacaNoMundo.troca(atual.objetos, novo), nil)
      volta!(mapa, atual, novo, minuto) if voltando && Caca.distancia(col, lin, destino['col'], destino['lin']) <= 1
    end

    def alvos_do_mapa(vila, mapa, minuto, agora)
      dia = Mundo::Clima.dia_do_clima(minuto)
      vila.sobreviventes.where(batimento_em: (agora - Saude::JANELA_ONLINE_S.seconds)..agora)
          .where("posicao ->> 'battle_map_id' = ?", mapa.id.to_s).order(:id).select do |s|
        chegada = s.posicao['dia_da_chegada']
        Saude.de_pe?(s) && (!s.protegido_ate || s.protegido_ate <= agora) && chegada && dia > chegada
      end
    end

    def tocha?(sobrevivente)
      sobrevivente.equipados.any? do |e|
        %w[main_hand off_hand].include?(e.casa) && e.item.api_index == 'tocha-de-galho'
      end
    end

    def iluminada?(col, lin, fogueiras, tochas)
      fogueiras.any? { |f| Termica.na_luz_plena?(dx: col - f['col'], dy: lin - f['lin']) } ||
        tochas.any? { |p| Caca.distancia(col, lin, p['col'], p['lin']) <= 4 }
    end

    # O REFÚGIO DA MATA (doc 50 §8, `lugar: refugio` do gerador): a clareira escondida na mata fechada onde se acampa em paz.
    # O lobo não morde nem nasce no raio dela (+ a margem), como na luz.
    REFUGIO = 'refugio'
    MARGEM_DO_REFUGIO = 2

    def refugios_do_mapa(mapa)
      mapa.mapa_blocos.where('objetos @> ?::jsonb', [{ tipo: 'lugar', lugar: REFUGIO }].to_json)
          .flat_map { |b| b.objetos.select { |o| o['tipo'] == 'lugar' && o['lugar'] == REFUGIO } }
    end

    def no_refugio?(col, lin, refugios)
      refugios.any? { |r| Caca.distancia(col, lin, r['col'], r['lin']) <= r['raio'].to_i + MARGEM_DO_REFUGIO }
    end

    def luz_do_mapa(mapa, vila, minuto)
      fogueiras = mapa.mapa_blocos.where('objetos @> ?::jsonb', [{ peca: Termica::FOGUEIRA_PECA }].to_json).lock
                     .flat_map { |b| b.objetos.select { |o| o['peca'] == Termica::FOGUEIRA_PECA && Termica.acesa?(o, minuto) } }
      hora = Mundo::Relogio.momento(minuto)[:hora]
      tochas = if vila && (hora >= 20 || hora < 5)
                 vila.sobreviventes.where("posicao ->> 'battle_map_id' = ?", mapa.id.to_s)
                     .includes(equipados: :item).select { |s| Saude.de_pe?(s) && tocha?(s) }.map(&:posicao)
               else []
               end
      # a tocha de poste acesa (R4) é luz fixa a noite toda: o lobo não morde no raio da tocha de galho (4 células)
      postes = mapa.mapa_blocos.where('objetos @> ?::jsonb', [{ peca: Palicada::TOCHA }].to_json)
                   .flat_map { |b| b.objetos.select { |o| o['peca'] == Palicada::TOCHA && Termica.acesa?(o, minuto) } }
      refugios = refugios_do_mapa(mapa)
      ->(col, lin) { iluminada?(col, lin, fogueiras, tochas + postes) || no_refugio?(col, lin, refugios) }
    end

    def lobos_do_mapa(mapa)
      mapa.mapa_blocos.where('objetos @> ?::jsonb', [{ tipo: MapaBloco::BICHO, especie: 'lobo' }].to_json)
          .order(:id).flat_map do |b|
        # os lobos da vila da coluna (R2), os da onda da 1ª defesa (R5) e o da prova da arma (R6, `prova`) são do mapa, não da
        # matilha: não recolhem de dia nem contam para a noite
        b.objetos.filter_map do |o|
          [b, o] if o['tipo'] == MapaBloco::BICHO && o['especie'] == 'lobo' && !o['vila_da_coluna'] && !o['onda'] && !o['prova']
        end
      end
    end

    def blocos_perto(mapa, col, lin, raio)
      pares = Servidores::Recursos.blocos_do_raio(mapa, col, lin, raio)
      mapa.mapa_blocos.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq).order(:id).lock
          .select { |b| pares.include?([b.bc, b.bl]) }
    end

    def noite_de(minuto)
      dia, hora = minuto.divmod(Mundo::Relogio::MINUTOS_NO_DIA)
      hora < 300 ? dia - 1 : dia
    end
  end
end
