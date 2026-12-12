# frozen_string_literal: true

module Sobreviventes
  # A FOGUEIRA e o ABRIGO no mundo (L1.13; `sobrevivencia.md` §4.5, §4.10, §4.11 e §4.13): o que muda o bloco, o
  # sobrevivente, a vila e a agenda. As contas são as de `Sobreviventes::Termica` (puras); aqui entram o dado (`hmac`,
  # pela chave da tentativa), o minuto de jogo de quem chama e as travas. Nada de relógio da máquina nem de sorteio por
  # conta própria (plano D11).
  #
  # - **A peça** mora no bloco do seu pé, com o tipo `peca` (`MapaBloco::PECA`). O kit do inventário a põe: a fogueira
  #   montada (apagada, com o combustível inicial) e o alpendre (2 lugares, +1 faixa). A coifa e a cama de folhas vão
  #   SOBRE a peça que já está lá (a fogueira ganha `coifa`, o alpendre ganha uma `cama`).
  # - **A fogueira** se acende por teste (SAB, Sobrevivência, CD 10; +5 com a lenha molhada), com a lasca de pedra no
  #   inventário de quem acende (a ferramenta, DD-114: não se gasta; sem ela, nem rola), um dado por tentativa de
  #   10 s reais; queima o combustível em minutos de jogo e se apaga sozinha no fim (`fogueira_apaga`, na agenda), à mão
  #   ou na chuva forte, se não tiver coifa (`clima`).
  # - **O abrigo:** o sobrevivente entra no alpendre (até os lugares) e sai; andar para fora dele também sai. A posição é
  #   a célula que o cliente informa (a conferência do movimento e do alcance é do L1.8).
  # - **A paliçada e a tocha de poste (R4):** o trecho e o portão da paliçada (1 célula, com `rumo` u/v; o portão alterna
  #   `aberto`) e a tocha de poste (acende perto de fogo e arde 8 h, `tocha_de_poste_apaga` na agenda). A brecha é do
  #   `Sobreviventes::Palicada`.
  # - **A faixa de cada um** (`faixa_de`): a base da estação e da hora, a luz plena de uma fogueira acesa, o abrigo, a
  #   cama, o molhado e o vento. A hora gelada, a leitura e o fim do descanso leem daqui.
  #
  # As travas, sempre nesta ordem: o sobrevivente, depois o bloco (a agenda só trava o bloco).
  module Acampamento
    module_function

    Recusa = Coleta::Recusa
    T = Termica
    LADO = MapaBloco::LADO
    COLISAO_LIVRE = %w[livre dificil].freeze

    # ───────────────────────────── a leitura ─────────────────────────────

    # A faixa do sobrevivente no minuto, com cada parte; e o que a explica (a chuva, o abrigo, as fogueiras por perto).
    def faixa_de(sobrevivente, vila:, minuto:)
      s = sobrevivente
      momento = Mundo::Relogio.momento(minuto)
      base = T.base(estacao: momento[:estacao], minuto_do_dia: minuto)
      chuva = T.chuva(vila.clima, minuto)
      alpendre = alpendre_de(s)
      onde = onde_esta(s, alpendre)
      fogueiras = onde ? fogueiras_perto(onde, minuto, clima: vila.clima) : []
      ao_fogo = fogueiras.any? { |f| f['acesa'] && f['na_luz_plena'] }
      abrigado = !alpendre.nil?
      molhado = T.molhado?(molhado_ate: s.molhado_ate, minuto: minuto, chuva: chuva, abrigado: abrigado)
      conta = T.faixa(base: base, fogueira: ao_fogo, abrigo_faixas: abrigado ? alpendre['faixas'].to_i : 0,
                      cama: abrigado && !s.deitado_em.nil? && tem_cama?(s, alpendre), molhado: molhado,
                      vento_forte: T.vento_forte?(vila.clima, minuto), roupa: Equipamento.frio_do(s))
      conta.merge('chuva' => chuva, 'abrigado' => abrigado, 'ao_fogo' => ao_fogo, 'molhado' => molhado,
                  'molhado_ate' => s.molhado_ate, 'onde' => onde, 'alpendre' => alpendre, 'fogueiras' => fogueiras)
    end

    # O que o HUD do acampamento lê (sem tela ainda).
    def para_api(sobrevivente, vila:, mundo:, minuto:)
      f = faixa_de(sobrevivente, vila: vila, minuto: minuto)
      dura = f['fogueiras'].select { |x| x['acesa'] }.map { |x| x['combustivel_min'] }.max
      {
        minuto: minuto,
        faixa: f.slice('faixa', 'base', 'correcao', 'partes'),
        molhado: f['molhado'], molhado_ate: f['molhado_ate'], ao_fogo: f['ao_fogo'],
        clima: { chuva: f['chuva'], vento_forte: T.vento_forte?(vila.clima, minuto), desde: vila.clima['desde'],
                 ate: vila.clima['ate'] },
        posicao: f['onde'],
        abrigo: f['alpendre'] && f['alpendre'].slice('id', 'battle_map_id', 'bc', 'bl', 'col', 'lin', 'lugares', 'faixas', 'camas')
                                              .merge('ocupantes' => ocupantes(f['alpendre']).pluck(:id)),
        fogueiras: f['fogueiras'],
        fogueira_salva: sobrevivente.fogueira_salva,
        aviso_do_por_do_sol: T.aviso_do_por_do_sol(minuto: minuto, fator: mundo.fator, fogo_dura_min: dura),
        tentativa_min: T.minutos_da_tentativa(mundo.fator),
      }
    end

    # onde o sobrevivente está: no alpendre, a célula do pé dele; senão, a posição informada (ou nil)
    def onde_esta(sobrevivente, alpendre)
      return { 'battle_map_id' => alpendre['battle_map_id'], 'col' => alpendre['col'], 'lin' => alpendre['lin'] } if alpendre

      p = sobrevivente.posicao
      p.is_a?(Hash) && p['battle_map_id'] ? p.slice('battle_map_id', 'col', 'lin') : nil
    end

    # As fogueiras da janela de blocos em volta da célula, com o que resta, a luz plena e a lenha molhada.
    def fogueiras_perto(onde, minuto, clima: nil)
      col, lin = onde.values_at('col', 'lin')
      MapaBloco.where(battle_map_id: onde['battle_map_id']).na_janela(col.div(LADO), lin.div(LADO), 1).flat_map do |b|
        b.objetos.select { |o| fogueira?(o) }.map do |o|
          dx = col - o['col']
          dy = lin - o['lin']
          { 'id' => o['id'], 'bc' => b.bc, 'bl' => b.bl, 'col' => o['col'], 'lin' => o['lin'], 'acesa' => T.acesa?(o, minuto),
            'coifa' => o['coifa'] == true, 'combustivel_min' => T.restante(o, minuto), 'apaga_em' => o['apaga_em'],
            'molhada' => T.molhada?(o, chuva: clima ? T.chuva(clima, minuto) : T::SEM_CHUVA, minuto: minuto),
            'na_luz_plena' => T.na_luz_plena?(dx: dx, dy: dy), 'dx' => dx, 'dy' => dy }
        end
      end
    end

    # o alpendre em que o sobrevivente está (o objeto do bloco, com o mapa e o bloco), ou nil
    def alpendre_de(sobrevivente)
      a = sobrevivente.abrigo
      return nil unless a.is_a?(Hash) && a['objeto_id']

      bloco = MapaBloco.find_by(battle_map_id: a['battle_map_id'], bc: a['bc'], bl: a['bl'])
      objeto = bloco&.objetos&.find { |o| o['id'] == a['objeto_id'] && alpendre?(o) }
      objeto && objeto.merge('battle_map_id' => a['battle_map_id'], 'bc' => a['bc'], 'bl' => a['bl'])
    end

    def ocupantes(alpendre)
      Sobrevivente.where("abrigo->>'objeto_id' = ? AND abrigo->>'battle_map_id' = ?", alpendre['id'],
                         alpendre['battle_map_id'].to_s).order(:id)
    end

    # a cama é de quem a pegou ao DEITAR no alpendre (`abrigo['cama']`, `reserva_a_cama!`) e só enquanto dorme
    def tem_cama?(sobrevivente, _alpendre)
      a = sobrevivente.abrigo
      !sobrevivente.deitado_em.nil? && a.is_a?(Hash) && a['cama'] == true
    end

    # A CAMA se pega ao deitar (ou ao entrar já deitado): a que sobra das camas do alpendre menos as de quem já dorme
    # nelas, e fica gravada no abrigo (`cama`) até o fim do descanso. Quem acorda a libera para o PRÓXIMO que deitar,
    # nunca para quem já dormia sem ela. Trava o bloco do alpendre (depois do sobrevivente, a ordem de sempre): dois que
    # deitam juntos não pegam a mesma.
    def reserva_a_cama!(sobrevivente)
      a = sobrevivente.abrigo
      return sobrevivente unless a.is_a?(Hash) && a['objeto_id'] && !sobrevivente.deitado_em.nil?

      bloco = MapaBloco.lock.find_by(battle_map_id: a['battle_map_id'], bc: a['bc'], bl: a['bl'])
      alpendre = bloco&.objetos&.find { |o| o['id'] == a['objeto_id'] && alpendre?(o) }
      livre = alpendre && ocupantes(alpendre.merge('battle_map_id' => a['battle_map_id']))
                          .where.not(id: sobrevivente.id).where.not(deitado_em: nil)
                          .where("abrigo->>'cama' = 'true'").count < alpendre['camas'].to_i
      sobrevivente.update!(abrigo: a.merge('cama' => livre == true))
      sobrevivente
    end

    def fogueira?(objeto)
      objeto['tipo'] == MapaBloco::PECA && objeto['peca'] == T::FOGUEIRA_PECA
    end

    # o abrigo: o alpendre do jogador ou a casa da vila da coluna (R2, DD-188; mesmos lugares e faixas, vêm do bloco)
    def alpendre?(objeto)
      objeto['tipo'] == MapaBloco::PECA && T::ABRIGOS.include?(objeto['peca'])
    end

    # ───────────────────────────── a peça ─────────────────────────────

    # Põe o kit do inventário na célula (col, lin): a peça nova, ou a coifa/cama SOBRE a peça cujo pé é essa célula.
    def coloca!(sobrevivente, mapa:, col:, lin:, item:, minuto:, ator: nil, rumo: nil)
      item = item.to_s
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        raise Recusa, 'não há esse item no inventário' unless Inventario.quantidades(sobrevivente)[item].to_i.positive?

        feito = if T::SOBRE.key?(item)
                  poe_sobre!(mapa, col, lin, item, T::SOBRE[item], ator)
                else
                  peca = T.peca_do_kit(item) || raise(Recusa, 'este item não se coloca no chão')
                  poe_a_peca!(sobrevivente, mapa, col, lin, peca, minuto, ator, rumo: rumo)
                end
        Inventario.tira!(sobrevivente, item => 1)
        feito
      end
    end

    def poe_a_peca!(sobrevivente, mapa, col, lin, peca, minuto, ator, rumo: nil)
      feito = monta_a_peca!(mapa, col, lin, peca, minuto, sobrevivente.id, ator, rumo: rumo)
      Oficinas.depois_de_posta!(sobrevivente.vila.mundo, mapa, feito[:peca], minuto: minuto)
      ArmadilhaDeCaca.marca!(sobrevivente.vila.mundo, mapa, feito[:peca], minuto) if peca == ArmadilhaDeCaca::PECA
      feito
    end

    # as peças que podem tomar o lugar de outra, na mesma célula: a paliçada reforçada do Tomé (R7) no lugar do trecho
    TOMA_O_LUGAR = { Palicada::REFORCADA => [Palicada::TRECHO] }.freeze

    # Monta a peça no mapa (o miolo do `poe_a_peca!`, também da obra do Tomé): confere a vila, o rumo, o chão e a pegada, e
    # grava no bloco do pé. `posta_por`: o id do sobrevivente (0 = a obra do artesão). `extra`: campos a mais do objeto.
    def monta_a_peca!(mapa, col, lin, peca, minuto, posta_por, ator, rumo: nil, extra: {})
      regra = T::PECAS.fetch(peca)
      rumo = confere_o_rumo!(peca, rumo)
      colunas, linhas = dimensoes_da(regra, rumo)
      celulas = (0...colunas).flat_map { |dx| (0...linhas).map { |dy| [col + dx, lin - dy] } }
      confere_a_vila!(mapa, regra, peca, col, lin)
      travados = trava_a_pegada(mapa, col, lin, celulas)
      bloco = travados.first
      celulas.each { |c, l| confere_o_chao!(mapa, travados, c, l) }
      tomadas, ocupadas = pecas_perto(mapa, col, lin).select { |o| (pegada(o) & celulas).any? }
                                                      .partition { |o| TOMA_O_LUGAR.fetch(peca, []).include?(o['peca']) }
      raise Recusa, "já há uma peça aqui (#{ocupadas.first['peca']})" if ocupadas.any?

      objeto = { 'id' => "peca-#{peca}-#{col}-#{lin}", 'tipo' => MapaBloco::PECA, 'peca' => peca, 'col' => col, 'lin' => lin,
                 'posta_em' => minuto, 'posta_por' => posta_por }
      objeto.merge!(campos_da_peca(peca, regra, colunas, linhas, rumo)).merge!(extra)
      restantes = bloco.objetos.reject { |o| tomadas.any? { |t| t['id'] == o['id'] } }
      grava!(bloco, restantes + [objeto], ator)
      { peca: objeto, bloco: { bc: bloco.bc, bl: bloco.bl, versao: bloco.versao } }
    end

    # o que cada peça guarda de estado no bloco além do pé
    def campos_da_peca(peca, regra, colunas, linhas, rumo)
      medidas = { 'colunas' => colunas, 'linhas' => linhas }
      medidas = medidas.merge('rumo' => rumo) if rumo
      case peca
      when T::FOGUEIRA_PECA then { 'acesa' => false, 'coifa' => false, 'combustivel_min' => T::FOGUEIRA.fetch('inicial_min') }
      when Palicada::PORTAO then medidas.merge('aberto' => false)
      when Palicada::TOCHA then medidas.merge('acesa' => false, 'combustivel_min' => regra.fetch('combustivel_min'))
      when Palicada::REFORCADA then medidas.merge('resiste' => regra.fetch('resiste'))
      when T::CANTEIRO then medidas.merge('estado' => 'vazio')
      when ArmadilhaDeCaca::PECA then medidas.merge('estado' => 'armada')
      when *T::ABRIGOS then regra.slice('lugares', 'faixas').merge(medidas).merge('camas' => 0)
      else medidas
      end
    end

    # as medidas (colunas × linhas) da peça no rumo: a que gira (`gira` do termica.json) troca com o rumo
    def dimensoes_da(regra, rumo)
      return regra['gira'].fetch(rumo) if regra['gira'] && rumo

      [regra.fetch('colunas', 1), regra.fetch('linhas', 1)]
    end

    # a regra da vila (R7): a oficina só se monta dentro dela (`na_vila`) e uma só de cada (`unica`)
    def confere_a_vila!(mapa, regra, peca, col, lin)
      raise Recusa, 'esta peça só se monta dentro da vila' if regra['na_vila'] && !Palicada.na_vila?(mapa, col, lin)
      return unless regra['unica']

      vila = mapa.recursos['vila_da_coluna']
      raise Recusa, 'a vila já tem essa oficina' if vila.is_a?(Hash) && Oficinas.pecas_da_vila(mapa, vila, [peca]).any?
    end

    # o rumo da peça na malha 45° (`u` = NE-SO, `v` = NO-SE; sem rumo, `u`): o trecho, o portão e as que giram; as outras não têm
    def confere_o_rumo!(peca, rumo)
      return nil unless [Palicada::TRECHO, Palicada::PORTAO].include?(peca) || T::PECAS.dig(peca, 'gira')

      rumo = (rumo.presence || MapaBloco::RUMOS_DA_PECA.first).to_s
      raise Recusa, 'o rumo é u ou v' unless MapaBloco::RUMOS_DA_PECA.include?(rumo)

      rumo
    end

    def poe_sobre!(mapa, col, lin, item, alvo, ator)
      bloco = trava_o_bloco(mapa, col, lin)
      objeto = bloco.objetos.find { |o| o['tipo'] == MapaBloco::PECA && o['peca'] == alvo && o['col'] == col && o['lin'] == lin }
      raise Recusa, "não há #{alvo.tr('_', ' ')} nesta célula" unless objeto

      novo = if alvo == T::FOGUEIRA_PECA
               raise Recusa, 'a fogueira já tem coifa' if objeto['coifa'] == true

               objeto.merge('coifa' => true)
             else
               raise Recusa, 'o alpendre já tem uma cama por lugar' if objeto['camas'].to_i >= objeto['lugares'].to_i

               objeto.merge('camas' => objeto['camas'].to_i + 1)
             end
      grava!(bloco, troca(bloco.objetos, novo), ator)
      { peca: novo, sobre: item, bloco: { bc: bloco.bc, bl: bloco.bl, versao: bloco.versao } }
    end

    # o chão aceita a peça: dentro do mapa, sem água e sem colisão (`blocos`: os travados da pegada)
    def confere_o_chao!(mapa, blocos, col, lin)
      raise Recusa, 'fora do mapa' unless col >= 0 && lin >= 0 && col < mapa.width && lin < mapa.height

      b = blocos.find { |x| x.tem_a_celula?(col, lin) }
      raise Recusa, 'fora do mapa' unless b
      raise Recusa, 'não se monta na água' unless b.na_grade('agua', col, lin) == 'seco'
      raise Recusa, 'o chão está ocupado' unless COLISAO_LIVRE.include?(b.na_grade('colisao', col, lin))
    end

    def pecas_perto(mapa, col, lin)
      mapa.mapa_blocos.na_janela(col.div(LADO), lin.div(LADO), 1).flat_map { |b| b.objetos.select { |o| o['tipo'] == MapaBloco::PECA } }
    end

    # as células da peça (o pé é o canto de baixo à esquerda)
    def pegada(objeto)
      (0...objeto.fetch('colunas', 1)).flat_map { |dx| (0...objeto.fetch('linhas', 1)).map { |dy| [objeto['col'] + dx, objeto['lin'] - dy] } }
    end

    # ───────────────────────────── a fogueira ─────────────────────────────

    # Acender: um teste por tentativa (a mesma janela de 10 s reais rola o mesmo dado). Pede a lasca no inventário de
    # quem acende (DD-114; não se gasta): sem ela, a recusa vem antes do dado. → { acendeu:, teste:, fogueira: }
    #
    # O RAIO DE FOGO (R6, `truque: 'raio-de-fogo'`, só de quem o sabe) faz o papel da lasca: acende sem ela, pelo mesmo teste, e
    # não dá combustível (a fogueira sem graveto nem lenha segue recusando).
    def acende!(sobrevivente, mapa:, col:, lin:, minuto:, mundo:, vila:, ator: nil, truque: nil)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        if truque && !(truque.to_s == Classe::RAIO_DE_FOGO && Classe.sabe_o_truque?(sobrevivente, truque))
          raise Recusa, 'você não sabe esse truque'
        end
        bloco, fogueira = a_fogueira!(mapa, col, lin, minuto)
        chuva = T.chuva(vila.clima, minuto)
        tem_lasca = truque.present? || Inventario.quantidades(sobrevivente)[T::FERRAMENTA].to_i.positive?
        recusa = T.recusa_de_acender(fogueira, chuva: chuva, minuto: minuto, tem_lasca: tem_lasca)
        raise Recusa, recusa if recusa

        molhada = T.molhada?(fogueira, chuva: chuva, minuto: minuto)
        teste = rola_o_acender(sobrevivente, mapa, bloco, fogueira, minuto, mundo, molhada)
        if teste['sucesso']
          fogueira = T.acendida(fogueira, minuto)
          grava!(bloco, troca(bloco.objetos, fogueira), ator)
          marca_o_fim_do_fogo!(mundo, mapa, bloco, fogueira)
        end
        { acendeu: teste['sucesso'], teste: teste, fogueira: fogueira, bloco: { bc: bloco.bc, bl: bloco.bl, versao: bloco.versao } }
      end
    end

    def rola_o_acender(sobrevivente, mapa, bloco, fogueira, minuto, mundo, molhada)
      cd = T.cd_para_acender(molhada: molhada)
      tentativa = T.tentativa(minuto: minuto, fator: mundo.fator)
      d20 = Dados::Teste.call(
        chave: "acender:mapa-#{mapa.id}:b-#{bloco.bc}-#{bloco.bl}:#{fogueira['id']}:sob-#{sobrevivente.id}:t-#{tentativa}",
        atributo: sobrevivente.modificador(T::FOGUEIRA.fetch('atributo')), proficiencia: Sobrevivente::PROFICIENCIA,
        proficiente: sobrevivente.proficiente?(T::FOGUEIRA.fetch('pericia')),
        situacional: Necessidades.penalidade_d20(sobrevivente.exaustao), cd: cd, fonte: :hmac,
        contexto: { 'mundo_id' => mundo.id, 'sobrevivente_id' => sobrevivente.id, 'mapa_id' => mapa.id,
                    'objeto_id' => fogueira['id'], 'causa' => 'acender', 'minuto' => minuto },
      )
      { 'sucesso' => d20.detalhe['sucesso'], 'natural' => d20.detalhe['natural'], 'total' => d20.total, 'cd' => cd,
        'molhada' => molhada, 'tentativa' => tentativa, 'rolagem_id' => d20.id, 'chave' => d20.chave }
    end

    # Alimentar com graveto e lenha do inventário: só o que cabe até o máximo.
    def alimenta!(sobrevivente, mapa:, col:, lin:, graveto:, lenha:, minuto:, mundo:, ator: nil)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        tem = Inventario.quantidades(sobrevivente)
        falta = { 'graveto' => graveto, 'lenha' => lenha }.select { |api, n| tem[api].to_i < n }
        raise Recusa, "falta #{falta.map { |api, n| "#{n - tem[api].to_i} #{api}" }.join(', ')}" if falta.any?
        raise Recusa, 'diga quantos gravetos ou lenhas' unless (graveto + lenha).positive?

        bloco, fogueira = a_fogueira!(mapa, col, lin, minuto)
        conta = T.alimenta(restante: T.restante(fogueira, minuto), graveto: graveto, lenha: lenha)
        raise Recusa, "a fogueira está cheia (até #{T::FOGUEIRA.fetch('maximo_min') / 60} h)" unless conta['cabe']

        Inventario.tira!(sobrevivente, conta['gasta'])
        acesa = T.acesa?(fogueira, minuto)
        fogueira = fogueira.merge('combustivel_min' => conta['restante'])
        fogueira = fogueira.merge('desde' => minuto, 'apaga_em' => minuto + conta['restante']) if acesa
        grava!(bloco, troca(bloco.objetos, fogueira), ator)
        marca_o_fim_do_fogo!(mundo, mapa, bloco, fogueira) if acesa
        { gastou: conta['gasta'], fogueira: fogueira, bloco: { bc: bloco.bc, bl: bloco.bl, versao: bloco.versao } }
      end
    end

    # Apagar à mão: o combustível que restava fica na fogueira.
    def apaga!(sobrevivente, mapa:, col:, lin:, minuto:, ator: nil)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        bloco, fogueira = a_fogueira!(mapa, col, lin, minuto)
        raise Recusa, 'a fogueira já está apagada' unless T.acesa?(fogueira, minuto)

        fogueira = T.apagada(fogueira, minuto)
        grava!(bloco, troca(bloco.objetos, fogueira), ator)
        { fogueira: fogueira, bloco: { bc: bloco.bc, bl: bloco.bl, versao: bloco.versao } }
      end
    end

    # A fogueira da célula no minuto: a que passou do `apaga_em` com o fim ainda por correr na agenda já está apagada
    # (o combustível acabou ali); quem a grava assim faz o `fogueira_apaga` velho, quando correr, não achar nada a fazer.
    def a_fogueira!(mapa, col, lin, minuto)
      bloco = trava_o_bloco(mapa, col, lin)
      fogueira = bloco.objetos.find { |o| fogueira?(o) && o['col'] == col && o['lin'] == lin }
      raise Recusa, 'não há fogueira nesta célula' unless fogueira

      fogueira = T.apagada(fogueira, minuto) if fogueira['acesa'] == true && !T.acesa?(fogueira, minuto)
      [bloco, fogueira]
    end

    # O FIM do combustível na agenda: a chave leva o minuto, então alimentar (ou reacender) marca outro, e o velho, quando
    # vence, vê que o `apaga_em` da fogueira mudou e não faz nada.
    def marca_o_fim_do_fogo!(mundo, mapa, bloco, fogueira)
      Mundo::Agenda::Marca.call(
        mundo, minuto: fogueira['apaga_em'], tipo: Mundo::Agenda::FogueiraApaga::TIPO,
        chave: "#{Mundo::Agenda::FogueiraApaga::TIPO}:mapa-#{mapa.id}:b-#{bloco.bc}-#{bloco.bl}:#{fogueira['id']}:min-#{fogueira['apaga_em']}",
        dados: { 'battle_map_id' => mapa.id, 'bc' => bloco.bc, 'bl' => bloco.bl, 'objeto_id' => fogueira['id'],
                 'apaga_em' => fogueira['apaga_em'] },
      )
    end

    # O fim do combustível (o handler `fogueira_apaga`): só se a fogueira ainda queima com aquele `apaga_em`.
    # → :apagou, :ja_mudou ou :sem_fogueira
    def apaga_pelo_fim!(mapa_id:, bc:, bl:, objeto_id:, apaga_em:, minuto:)
      bloco = MapaBloco.lock.find_by(battle_map_id: mapa_id, bc: bc, bl: bl)
      fogueira = bloco&.objetos&.find { |o| o['id'] == objeto_id && fogueira?(o) }
      return :sem_fogueira unless fogueira
      return :ja_mudou unless fogueira['acesa'] == true && fogueira['apaga_em'] == apaga_em

      grava!(bloco, troca(bloco.objetos, T.apagada(fogueira, minuto)), nil)
      :apagou
    end

    # ───────────────────────────── a paliçada e a tocha de poste (R4) ─────────────────────────────

    # Abre ou fecha o portão da célula (E no portão): o estado `aberto` da peça, alternado. O portão fechado bloqueia o
    # caminho (a colisão é do cliente, `pegadasDasPecasDoMundo`); o aberto deixa passar. → { portao:, aberto:, bloco: }
    def alterna_o_portao!(sobrevivente, mapa:, col:, lin:, ator: nil)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        bloco = trava_o_bloco(mapa, col, lin)
        portao = bloco.objetos.find { |o| o['tipo'] == MapaBloco::PECA && o['peca'] == Palicada::PORTAO && o['col'] == col && o['lin'] == lin }
        raise Recusa, 'não há portão nesta célula' unless portao

        novo = portao.merge('aberto' => portao['aberto'] != true)
        grava!(bloco, troca(bloco.objetos, novo), ator)
        { portao: novo, aberto: novo['aberto'], bloco: { bc: bloco.bc, bl: bloco.bl, versao: bloco.versao } }
      end
    end

    RAIO_DO_FOGO_DA_TOCHA = 2

    # ACENDE a tocha de poste (E perto de fogo): precisa de fogo por perto (uma fogueira acesa a até RAIO_DO_FOGO_DA_TOCHA
    # células da tocha, ou a tocha de galho acesa na mão de quem acende), e arde `combustivel_min` (8 h de jogo) de uma vez:
    # o fim vai para a agenda (`tocha_de_poste_apaga`). Já acesa ou já gasta, recusa; a chuva forte não deixa acender.
    # → { tocha:, bloco: }
    def acende_a_tocha!(sobrevivente, mapa:, col:, lin:, minuto:, vila:, ator: nil)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        bloco, tocha = a_tocha!(mapa, col, lin, minuto)
        raise Recusa, 'a tocha já está acesa' if T.acesa?(tocha, minuto)
        raise Recusa, 'a tocha já queimou até o fim' unless T.restante(tocha, minuto).positive?
        raise Recusa, 'a chuva forte apaga a tocha' if T.chuva(vila.clima, minuto) == T::CHUVA_FORTE
        raise Recusa, 'precisa de fogo perto para acender a tocha' unless fogo_perto?(sobrevivente, mapa, tocha, minuto)

        tocha = T.acendida(tocha, minuto)
        grava!(bloco, troca(bloco.objetos, tocha), ator)
        marca_o_fim_da_tocha!(sobrevivente.vila.mundo, mapa, bloco, tocha)
        { tocha: tocha, bloco: { bc: bloco.bc, bl: bloco.bl, versao: bloco.versao } }
      end
    end

    def tocha_de_poste?(objeto)
      objeto['tipo'] == MapaBloco::PECA && objeto['peca'] == Palicada::TOCHA
    end

    # a tocha de poste da célula no minuto: a que passou do `apaga_em` com o fim ainda por correr já está apagada
    def a_tocha!(mapa, col, lin, minuto)
      bloco = trava_o_bloco(mapa, col, lin)
      tocha = bloco.objetos.find { |o| tocha_de_poste?(o) && o['col'] == col && o['lin'] == lin }
      raise Recusa, 'não há tocha de poste nesta célula' unless tocha

      tocha = T.apagada(tocha, minuto) if tocha['acesa'] == true && !T.acesa?(tocha, minuto)
      [bloco, tocha]
    end

    # fogo por perto da tocha: a fogueira acesa (raio 2, Chebyshev) ou a tocha de galho acesa na mão de quem acende
    def fogo_perto?(sobrevivente, mapa, tocha, minuto)
      na_mao = sobrevivente.equipados.any? { |e| e.queima_ate.to_i > minuto && Equipamento::MAOS.include?(e.casa) }
      return true if na_mao

      pecas_perto(mapa, tocha['col'], tocha['lin']).any? do |o|
        fogueira?(o) && T.acesa?(o, minuto) && [(o['col'] - tocha['col']).abs, (o['lin'] - tocha['lin']).abs].max <= RAIO_DO_FOGO_DA_TOCHA
      end
    end

    def marca_o_fim_da_tocha!(mundo, mapa, bloco, tocha)
      Mundo::Agenda::Marca.call(
        mundo, minuto: tocha['apaga_em'], tipo: Mundo::Agenda::TochaDePosteApaga::TIPO,
        chave: "#{Mundo::Agenda::TochaDePosteApaga::TIPO}:mapa-#{mapa.id}:b-#{bloco.bc}-#{bloco.bl}:#{tocha['id']}:min-#{tocha['apaga_em']}",
        dados: { 'battle_map_id' => mapa.id, 'bc' => bloco.bc, 'bl' => bloco.bl, 'objeto_id' => tocha['id'],
                 'apaga_em' => tocha['apaga_em'] },
      )
    end

    # O fim das 8 h (o handler `tocha_de_poste_apaga`): só se a tocha ainda arde com aquele `apaga_em`.
    # → :apagou, :ja_mudou ou :sem_tocha
    def apaga_a_tocha_pelo_fim!(mapa_id:, bc:, bl:, objeto_id:, apaga_em:, minuto:)
      bloco = MapaBloco.lock.find_by(battle_map_id: mapa_id, bc: bc, bl: bl)
      tocha = bloco&.objetos&.find { |o| o['id'] == objeto_id && tocha_de_poste?(o) }
      return :sem_tocha unless tocha
      return :ja_mudou unless tocha['acesa'] == true && tocha['apaga_em'] == apaga_em

      grava!(bloco, troca(bloco.objetos, T.apagada(tocha, minuto)), nil)
      :apagou
    end

    # ───────────────────────────── o clima (o handler `clima`) ─────────────────────────────

    # Aplica o clima novo na vila: a chuva forte apaga as fogueiras sem coifa e as tochas de quem está sem abrigo (DD-186,
    # `tochas_apagadas`: os ids); o fim da chuva deixa secando a lenha das apagadas sem coifa (1 h) e quem estava ao relento
    # (1 h; 10 min ao fogo).
    def muda_o_clima!(vila, minuto:, chuva:, vento_forte:, ate:)
      antes = vila.clima['chuva'].presence || T::SEM_CHUVA
      vila.update!(clima: { 'chuva' => chuva, 'vento_forte' => vento_forte == true, 'desde' => minuto, 'ate' => ate }.compact)
      parou = antes != T::SEM_CHUVA && chuva == T::SEM_CHUVA
      # as travas na ordem de sempre: os sobreviventes, depois os blocos
      secando = parou ? secam_depois_da_chuva!(vila, minuto) : {}
      tochas = chuva == T::CHUVA_FORTE ? Equipamento.apaga_as_da_chuva!(vila, minuto: minuto) : []
      fogo = fogueiras_na_chuva!(vila, minuto: minuto, forte: chuva == T::CHUVA_FORTE, parou: parou)
      { 'antes' => antes, 'chuva' => chuva, 'vento_forte' => vento_forte == true, 'ate' => ate }.merge(fogo)
                                                                                               .merge('secando' => secando, 'tochas_apagadas' => tochas)
    end

    def fogueiras_na_chuva!(vila, minuto:, forte:, parou:)
      apagadas = []
      molhadas = []
      return { 'apagadas' => apagadas, 'molhadas' => molhadas } unless forte || parou

      mapas = vila.mapas_em_blocos.select(:id)
      MapaBloco.where(battle_map_id: mapas).where('objetos @> ?', [{ 'peca' => T::FOGUEIRA_PECA }].to_json)
               .order(:id).lock.each do |bloco|
        objetos = bloco.objetos.map do |o|
          next o unless fogueira?(o) && o['coifa'] != true

          if forte && T.acesa?(o, minuto)
            apagadas << o['id']
            T.apagada(o, minuto)
          elsif parou && !T.acesa?(o, minuto)
            molhadas << o['id']
            o.merge('molhada_ate' => minuto + T::SECAR.fetch('ao_ar_min'))
          else
            o
          end
        end
        grava!(bloco, objetos, nil) if objetos != bloco.objetos
      end
      { 'apagadas' => apagadas, 'molhadas' => molhadas }
    end

    def secam_depois_da_chuva!(vila, minuto)
      vila.sobreviventes.order(:id).lock.reject { |s| Saude.morto?(s) }.each_with_object({}) do |s, feito|
        f = faixa_de(s, vila: vila, minuto: minuto)
        molhado = !f['abrigado'] || f['molhado']
        novo = T.seca(molhado_ate: s.molhado_ate, minuto: minuto, molhado: molhado, na_chuva: false,
                      abrigado: f['abrigado'], ao_fogo: f['ao_fogo'])
        next if novo == s.molhado_ate

        s.update!(molhado_ate: novo)
        feito[s.id.to_s] = novo
      end
    end

    # ───────────────────────────── o abrigo e a posição ─────────────────────────────

    def abriga!(sobrevivente, mapa:, col:, lin:, minuto:, vila:)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        bloco = trava_o_bloco(mapa, col, lin)
        alpendre = bloco.objetos.find { |o| alpendre?(o) && o['col'] == col && o['lin'] == lin }
        raise Recusa, 'não há alpendre nesta célula' unless alpendre

        alvo = alpendre.merge('battle_map_id' => mapa.id, 'bc' => bloco.bc, 'bl' => bloco.bl)
        outros = ocupantes(alvo).where.not(id: sobrevivente.id).count
        raise Recusa, 'o alpendre está cheio' if outros >= alpendre['lugares'].to_i

        # quem entra molhado só pela chuva (sem prazo gravado) segue molhado: seca em 10 min no abrigo
        molhado = faixa_de(sobrevivente, vila: vila, minuto: minuto)['molhado']
        sobrevivente.update!(abrigo: { 'battle_map_id' => mapa.id, 'bc' => bloco.bc, 'bl' => bloco.bl, 'objeto_id' => alpendre['id'] },
                             posicao: posicao_com_chegada(sobrevivente, mapa, col, lin, minuto))
        reserva_a_cama!(sobrevivente)
        seca!(sobrevivente, vila: vila, minuto: minuto, molhado_antes: molhado)
      end
    end

    def sai_do_abrigo!(sobrevivente, minuto:, vila:)
      sobrevivente.with_lock do
        sobrevivente.update!(abrigo: nil) if sobrevivente.abrigo
        seca!(sobrevivente, vila: vila, minuto: minuto)
      end
    end

    # A célula informada pelo cliente; sair da pegada do alpendre sai do abrigo.
    def posiciona!(sobrevivente, mapa:, col:, lin:, minuto:, vila:)
      raise Recusa, 'fora do mapa' unless col < mapa.width && lin < mapa.height

      sobrevivente.with_lock do
        alpendre = alpendre_de(sobrevivente)
        fora = alpendre && (alpendre['battle_map_id'] != mapa.id || !pegada(alpendre).include?([col, lin]))
        sobrevivente.update!(posicao: posicao_com_chegada(sobrevivente, mapa, col, lin, minuto),
                             abrigo: fora ? nil : sobrevivente.abrigo)
        seca!(sobrevivente, vila: vila, minuto: minuto)
      end
    end

    # Os sobreviventes anteriores à matilha ganham o seu dia individual na primeira posição nova.
    def posicao_com_chegada(sobrevivente, mapa, col, lin, minuto)
      anterior = sobrevivente.posicao || {}
      anterior.merge('dia_da_chegada' => anterior['dia_da_chegada'] || Mundo::Clima.dia_da_chegada(minuto),
                     'battle_map_id' => mapa.id, 'col' => col, 'lin' => lin, 'minuto' => minuto)
    end

    # ───────────────────────────── a fogueira salva (doc 54 S5a) ─────────────────────────────

    # SALVAR AQUI: na fogueira ACESA, com o pé na luz plena dela e fora de combate, a fogueira vira o ponto de volta do
    # sobrevivente (a queda da internet com o combate já encerrado, a S5c). `pe`: a célula do pé que o cliente informa
    # junto (a `posicao` vai a cada passo e pode estar um pouco atrás); só vale a até `FOLGA_DO_PE` células da `posicao`
    # guardada NO MESMO mapa, senão salvar viraria teletransporte. Sem `pe`, a `posicao`. Devolve a fogueira salva.
    FOLGA_DO_PE = 4

    def salva_na_fogueira!(sobrevivente, mapa:, col:, lin:, minuto:, agora:, pe: nil)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        raise Recusa, 'não dá para salvar no meio de um combate' if EncontroDaCaca.em_combate?(sobrevivente, agora)

        _bloco, fogueira = a_fogueira!(mapa, col, lin, minuto)
        raise Recusa, 'a fogueira precisa estar acesa' unless T.acesa?(fogueira, minuto)

        onde = onde_esta(sobrevivente, alpendre_de(sobrevivente))
        if pe && onde && onde['battle_map_id'] == mapa.id &&
           [(pe[:col] - onde['col']).abs, (pe[:lin] - onde['lin']).abs].max <= FOLGA_DO_PE
          onde = { 'battle_map_id' => mapa.id, 'col' => pe[:col], 'lin' => pe[:lin] }
        end
        perto = onde && onde['battle_map_id'] == mapa.id &&
                T.na_luz_plena?(dx: onde['col'] - col, dy: onde['lin'] - lin)
        raise Recusa, 'chegue perto da fogueira' unless perto

        grava_a_fogueira_salva!(sobrevivente, mapa.id, fogueira, minuto)
      end
    end

    # O fim de um descanso perto de uma fogueira acesa também salva (a mais perto, na luz plena). Sem posição, sem fogueira
    # acesa ao lado ou em combate, não muda nada. → a fogueira salva, ou nil
    def salva_no_descanso!(sobrevivente, minuto:, agora: Time.current)
      onde = onde_esta(sobrevivente, alpendre_de(sobrevivente))
      return nil unless onde

      mapa = BattleMap.find_by(id: onde['battle_map_id'])
      return nil if mapa.nil? || EncontroDaCaca.em_combate?(sobrevivente, agora)

      f = fogueiras_perto(onde, minuto).select { |x| x['acesa'] && x['na_luz_plena'] }
                                       .min_by { |x| (x['dx'] * x['dx']) + (x['dy'] * x['dy']) }
      f && grava_a_fogueira_salva!(sobrevivente, mapa.id, f, minuto)
    end

    def grava_a_fogueira_salva!(sobrevivente, battle_map_id, fogueira, minuto)
      salva = { 'battle_map_id' => battle_map_id, 'col' => fogueira['col'], 'lin' => fogueira['lin'],
                'objeto_id' => fogueira['id'], 'minuto' => minuto }
      sobrevivente.update!(fogueira_salva: salva)
      salva
    end

    # O molhado seca ao fogo ou no abrigo (10 min) e ao ar livre sem chuva (1 h). `molhado_antes`: o molhado de antes da
    # mudança (entrar no abrigo tira a chuva da conta, não a água da roupa). → a faixa de agora
    def seca!(sobrevivente, vila:, minuto:, molhado_antes: false)
      f = faixa_de(sobrevivente, vila: vila, minuto: minuto)
      novo = T.seca(molhado_ate: sobrevivente.molhado_ate, minuto: minuto, molhado: f['molhado'] || molhado_antes == true,
                    na_chuva: f['chuva'] != T::SEM_CHUVA, abrigado: f['abrigado'], ao_fogo: f['ao_fogo'])
      return f if novo == sobrevivente.molhado_ate

      sobrevivente.update!(molhado_ate: novo)
      faixa_de(sobrevivente, vila: vila, minuto: minuto)
    end

    # ───────────────────────────── dormir no frio (o fim do descanso) ─────────────────────────────

    # O teste do frio no fim do descanso: a base mais fria da janela do descanso (de hora em hora) com as correções de
    # agora (a fogueira que ainda queima, o abrigo, a cama, o molhado). Em FRIA ou pior, CON CD 10 (a resistência a frio
    # dá vantagem, a exaustão tira); na falha o descanso não conta. Uma chave por descanso: os dois caminhos que fecham
    # (o levantar e a virada) rolam o mesmo.
    def frio_no_descanso!(sobrevivente, minuto:, contexto: {})
      s = sobrevivente
      fim = s.deitado_em + Necessidades::DESCANSO_LONGO_MIN
      bases = T.amostras_do_descanso(deitado_em: s.deitado_em, fim: fim).map do |m|
        T.base(estacao: Mundo::Relogio.momento(m)[:estacao], minuto_do_dia: m)
      end
      base = T.pior(bases)
      agora = faixa_de(s, vila: s.vila, minuto: minuto)
      faixa = Necessidades.faixa(base, agora['correcao'])
      teste = T.frio_no_descanso(faixa: faixa)['pede'] ? rola_o_frio_do_descanso(s, contexto.merge('minuto' => minuto)) : nil
      T.frio_no_descanso(faixa: faixa, sucesso: teste && teste['sucesso'])
       .merge('base' => base, 'correcao' => agora['correcao'], 'faixa' => faixa, 'teste' => teste)
    end

    def rola_o_frio_do_descanso(sobrevivente, contexto)
      cd = T::FRIO_NO_DESCANSO.fetch('cd')
      d20 = Dados::Teste.call(
        chave: "descanso:frio:sob-#{sobrevivente.id}:deitado-#{sobrevivente.deitado_em}",
        atributo: sobrevivente.modificador('con'), situacional: Necessidades.penalidade_d20(sobrevivente.exaustao),
        vantagem: Necessidades.vantagem_contra_o_frio(sobrevivente.tracos['resistencias']), cd: cd, fonte: :hmac,
        contexto: contexto.merge('sobrevivente_id' => sobrevivente.id, 'causa' => 'frio_no_descanso'),
      )
      { 'sucesso' => d20.detalhe['sucesso'], 'natural' => d20.detalhe['natural'], 'total' => d20.total, 'cd' => cd,
        'vantagem' => d20.detalhe['vantagem'], 'rolagem_id' => d20.id, 'chave' => d20.chave }
    end

    # ───────────────────────────── os detalhes ─────────────────────────────

    def de_pe!(sobrevivente)
      raise Recusa, 'o sobrevivente não está de pé' unless Saude.de_pe?(sobrevivente)
    end

    def trava_o_bloco(mapa, col, lin)
      mapa.garante_blocos!([[col.div(LADO), lin.div(LADO)]])
      bloco = mapa.mapa_blocos.lock.find_by(bc: col.div(LADO), bl: lin.div(LADO))
      raise Recusa, 'fora do mapa' unless bloco&.tem_a_celula?(col, lin)

      bloco
    end

    # Trava os blocos que a pegada toca, numa consulta só e em ordem de id (a ordem de sempre entre blocos): duas peças
    # cuja pegada se cruza na borda disputam o mesmo bloco, e a segunda espera a primeira. → os travados, o do pé primeiro
    def trava_a_pegada(mapa, col, lin, celulas)
      pares = celulas.map { |c, l| [c.div(LADO), l.div(LADO)] }.uniq
      mapa.garante_blocos!(pares)
      travados = mapa.mapa_blocos.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq).order(:id).lock.to_a
      pe = travados.find { |b| b.tem_a_celula?(col, lin) }
      raise Recusa, 'fora do mapa' unless pe

      [pe] + (travados - [pe])
    end

    def troca(objetos, novo)
      objetos.map { |o| o['id'] == novo['id'] ? novo : o }
    end

    def grava!(bloco, objetos, ator)
      bloco.objetos = objetos
      bloco.versao += 1
      bloco.avisa_depois_do_commit!(ator: ator)
      raise Recusa, bloco.errors.full_messages.join('; ') unless bloco.save
    end
  end
end
