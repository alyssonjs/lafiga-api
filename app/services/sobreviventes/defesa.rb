# frozen_string_literal: true

module Sobreviventes
  # A ONDA DA 1ª DEFESA da vila da coluna (R5, DD-188; `roteiro-dos-dias.md` §11): o dia 5 do roteiro. Com a paliçada
  # fechada (R4) e o grupo sem `primeira_defesa_em`, a onda chega às 22h de jogo (uma por noite) pela mata. O servidor é a
  # fonte da verdade: a onda mora no mapa e é tiqueada a cada 5 s pelo `ProcessoRelogio#pista_rapida`, ao lado da matilha.
  #
  # O estado (sempre dentro da trava do mapa; sem tabela):
  # - `recursos['onda']`: a onda EM CURSO → { noite:, inicio:, prazo:, online:, ids: [os lobos], lider: }. Some ao fim.
  # - `recursos['vila_da_coluna']`: `primeira_defesa_em` (o minuto da vitória), `ultima_perdida_em`, `ultima_onda_noite`
  #   (a noite da última onda, para vir uma só por noite), `ondas` (quantas já vieram), `ultima_onda` e `ultima_derrota`
  #   (o resumo, para a mesa e o ensaio).
  # - o `estado` que o `GET …/vila` mostra: `vencida` (tem `primeira_defesa_em`) › `em_curso` (tem a onda) › `perdida`
  #   (tem `ultima_perdida_em`, até a próxima onda chegar) › `aguardando`.
  #
  # Os lobos da onda são `bicho` nos blocos como os da matilha, mas marcados `onda: true` (o líder também `lider: true`,
  # 15 PV em `pv_max`): a `Matilha` os ignora e a `Moradores.lobos_na_vila` os conta. Cada tique, o lobo:
  # - vem da mata (spawn a 26–30 células do centro, junto, pelo lado sorteado pela semente) para o jogador mais perto
  #   (fora da luz primeiro) ou, sem jogador ao alcance, para o centro. O caminho é uma busca em largura de 4 vizinhas,
  #   a mesma conta do anel da `Palicada`: o trecho e o portão fechado bloqueiam, o portão ABERTO e a brecha deixam
  #   passar; sem caminho, o lobo para na célula alcançável mais perto do alvo (rente à paliçada).
  # - morde o jogador do lado (4 vizinhas, não pela quina) pela mesma `Matilha.morde!`, e nunca quem está na luz
  #   (`Matilha.luz_do_mapa`: fogueira, tocha na mão, tocha de poste). Morador em casa não é alvo.
  # - foge com ≤ 25% dos PV (a moral do `caca.json`) para o ponto de onde veio e some ao chegar; o líder só foge depois
  #   que nenhum outro lobo luta. Sem caminho de fuga, o lobo acuado luta.
  #
  # O fim: VITÓRIA quando não resta lobo vivo (todos fugiram ou caíram) e nenhum jogador morreu na onda; DERROTA ao chegar
  # o prazo (4h) com a onda viva, ou na morte de um jogador: a matilha vai embora, quebra 1 trecho de paliçada (o mais
  # perto do lobo), leva a carne do depósito (o projeto ainda não tem depósito: registra `carne: 'sem_deposito'` e
  # avisa no log), 1 morador cai (o da casa mais perto da brecha; socorrível por `Moradores.socorre!`) e a onda volta na
  # noite seguinte. Ninguém morre de vez.
  module Defesa
    module_function

    Recusa = Caca::Recusa
    # a região de trabalho em volta do centro da vila (em células); o spawn fica entre SPAWN.min e SPAWN.max
    RAIO = 34
    SPAWN = (26..30)
    # a janela em que a onda pode começar: das 22h às 2h; a derrota é às 4h (PRAZO_MIN depois das 22h)
    DE_MIN = 22 * 60
    ATE_MIN = 2 * 60
    PRAZO_MIN = 6 * 60
    PV_DO_LIDER = 15
    VIZINHAS = Palicada::VIZINHAS

    # --- o que o cliente lê ---

    def estado(mapa)
      vila = mapa&.recursos&.dig('vila_da_coluna')
      return nil unless vila.is_a?(Hash)
      return 'vencida' if vila['primeira_defesa_em']
      return 'em_curso' if mapa.recursos['onda'].is_a?(Hash)
      return 'perdida' if vila['ultima_perdida_em']

      'aguardando'
    end

    # → { estado:, primeira_defesa_em:, ultima_perdida_em:, ultima_derrota: } ou nil sem a vila da coluna
    def para_api(mapa)
      estado = estado(mapa)
      return nil unless estado

      vila = mapa.recursos['vila_da_coluna']
      corpo = { estado: estado, primeira_defesa_em: vila['primeira_defesa_em'], ultima_perdida_em: vila['ultima_perdida_em'] }
      corpo[:ultima_derrota] = vila['ultima_derrota'] if vila['ultima_derrota']
      corpo
    end

    # --- o tique ---

    def tique!(agora:)
      ids = BattleMap.where(armazenamento: 'blocos').where("recursos ? 'vila_da_coluna'").pluck(:id)
      ids.sum do |id|
        tique_no_mapa!(BattleMap.find(id), agora: agora) ? 1 : 0
      rescue StandardError => e
        Rails.logger.error("[defesa] o mapa #{id} falhou: #{e.class}: #{e.message}")
        0
      end
    end

    # → a onda (hash) depois do tique, ou nil se nada havia a fazer
    def tique_no_mapa!(mapa, agora:)
      vila = vila_do(mapa)
      mundo = vila&.mundo
      return nil unless mundo

      minuto = mundo.minuto_em(agora)
      return nil unless mapa.recursos['onda'].is_a?(Hash) || na_hora_de_vir?(mapa, minuto)

      BattleMap.transaction do
        # a mesma ordem da matilha: o sobrevivente antes do mapa e dos blocos
        vila.sobreviventes.order(:id).lock.load
        mapa.lock!
        if mapa.recursos['onda'].is_a?(Hash)
          anda_a_onda!(mapa, vila, mundo, minuto, agora)
        elsif na_hora_de_vir?(mapa, minuto) && (vila_fechada?(mapa) || mapa.recursos.dig('vila_da_coluna', 'ultima_perdida_em'))
          online = online_no_mapa(vila, mapa, agora)
          comeca!(mapa, minuto: minuto, online: online) if online.positive?
        end
        mapa.recursos['onda']
      end
    end

    # O ensaio (rota dev): a onda chega AGORA, sem hora nem paliçada; refaz a vitória se já houve (dev). → a onda
    def forca!(mapa, agora:)
      vila = vila_do(mapa)
      mundo = vila&.mundo
      raise Recusa, 'o mapa não tem a vila da coluna' unless mundo && mapa.recursos['vila_da_coluna'].is_a?(Hash)

      BattleMap.transaction do
        vila.sobreviventes.order(:id).lock.load
        mapa.lock!
        raise Recusa, 'a onda já está em curso' if mapa.recursos['onda'].is_a?(Hash)

        centro = mapa.recursos['vila_da_coluna']
        mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => centro.except('primeira_defesa_em'))) if centro['primeira_defesa_em']
        comeca!(mapa, minuto: mundo.minuto_em(agora), online: [online_no_mapa(vila, mapa, agora), 1].max)
        raise Recusa, 'sem lugar para a onda chegar' unless mapa.recursos['onda'].is_a?(Hash)

        mapa.recursos['onda']
      end
    end

    # --- a chegada ---

    def na_hora_de_vir?(mapa, minuto)
      vila = mapa.recursos['vila_da_coluna']
      return false unless vila.is_a?(Hash) && vila['primeira_defesa_em'].nil?

      hora = minuto % Mundo::Relogio::MINUTOS_NO_DIA
      (hora >= DE_MIN || hora < ATE_MIN) && vila['ultima_onda_noite'] != Matilha.noite_de(minuto)
    end

    def vila_fechada?(mapa)
      Palicada.da_vila(mapa)&.fetch(:fechado) == true
    end

    # 1 online → 2 lobos; 2 → 2 + o líder; 3 ou mais → 3 + o líder
    def tamanho(online)
      { lobos: online >= 3 ? 3 : 2, lider: online >= 2 }
    end

    # os online como a matilha conta: batimento na janela, de pé, sem a proteção, neste mapa
    def online_no_mapa(vila, mapa, agora)
      vila.sobreviventes.where(batimento_em: (agora - Saude::JANELA_ONLINE_S.seconds)..agora)
          .where('pv > 0').where('protegido_ate IS NULL OR protegido_ate <= ?', agora)
          .where("posicao ->> 'battle_map_id' = ?", mapa.id.to_s).count
    end

    def comeca!(mapa, minuto:, online:)
      vila = mapa.recursos.fetch('vila_da_coluna')
      noite = Matilha.noite_de(minuto)
      blocos = regiao(mapa, vila)
      luz = Matilha.luz_do_mapa(mapa, vila_do(mapa), minuto)
      celulas = celulas_de_chegada(mapa, vila, blocos, luz, noite)
      tam = tamanho(online)
      return nil if celulas.empty?

      novos = []
      (tam[:lider] ? [:lider] : []).concat(Array.new(tam[:lobos]) { |i| i + 1 }).each do |quem|
        escolhido = celulas.shift
        break unless escolhido

        bloco, celula = escolhido
        lobo = CacaNoMundo.novo_bicho('lobo', celula.col, celula.lin).merge(
          'id' => "bicho-onda-#{minuto}-#{quem}-#{mapa.id}", 'onda' => true,
        )
        lobo = lobo.merge('lider' => true, 'pv' => PV_DO_LIDER, 'pv_max' => PV_DO_LIDER) if quem == :lider
        CacaNoMundo.grava!(bloco, bloco.objetos + [lobo], nil)
        novos << lobo
      end
      onda = { 'noite' => noite, 'inicio' => minuto, 'prazo' => minuto + PRAZO_MIN, 'online' => online,
               'ids' => novos.map { |l| l['id'] }, 'lider' => novos.find { |l| l['lider'] }&.fetch('id') }
      grava_vila!(mapa, vila.merge('ultima_onda_noite' => noite, 'ondas' => vila['ondas'].to_i + 1),
                  'onda' => onda)
      onda
    end

    # as células livres (e fora da luz) a SPAWN do centro, agrupadas em volta de um ponto sorteado pela semente: a onda
    # vem de UM lado da mata
    def celulas_de_chegada(mapa, vila, blocos, luz, noite)
      grades = blocos.to_h { |b| [b, Servidores::Recursos.grades(b)] }
      todas = blocos.flat_map do |b|
        Servidores::Recursos.celulas(b).filter_map do |c|
          d = Caca.distancia(c.col, c.lin, vila['col'], vila['lin'])
          [b, c] if SPAWN.cover?(d) && !luz.call(c.col, c.lin) && Servidores::Recursos.livre?(b, grades.fetch(b), c)
        end
      end
      return [] if todas.empty?

      rng = Random.new(Servidores::Recursos.semente(mapa, "onda-#{noite}"))
      _, ancora = todas.sort_by { |_, c| [c.lin, c.col] }.then { |l| l[rng.rand(l.size)] }
      todas.sort_by { |_, c| [Caca.distancia(c.col, c.lin, ancora.col, ancora.lin), c.lin, c.col] }
    end

    # --- a onda andando ---

    def anda_a_onda!(mapa, vila, mundo, minuto, agora)
      onda = mapa.recursos.fetch('onda')
      centro = mapa.recursos.fetch('vila_da_coluna')
      blocos = regiao(mapa, centro)
      vivos = lobos_da_onda(blocos, onda).select { |_, l| l['estado'] == 'vivo' }
      abatidos = lobos_da_onda(blocos, onda).count { |_, l| l['estado'] == 'abatido' }

      return perde!(mapa, centro, blocos, vivos, minuto, 'jogador_morto') if jogador_morto?(vila, onda)
      return vence!(mapa, centro, minuto, abatidos, onda) if vivos.empty?
      return perde!(mapa, centro, blocos, vivos, minuto, 'prazo') if minuto >= onda['prazo']

      luz = Matilha.luz_do_mapa(mapa, vila, minuto)
      alvos = Matilha.alvos_do_mapa(vila, mapa, minuto, agora).select do |s|
        Caca.distancia(s.posicao['col'], s.posicao['lin'], centro['col'], centro['lin']) <= RAIO - 2
      end
      campo = campo_dos(blocos)
      tique = (agora.to_f / 5).floor
      vivos.map { |_, l| l['id'] }.each do |id|
        bloco, lobo = acha(blocos, id)
        next unless lobo && lobo['estado'] == 'vivo' && lobo['tique_em'] != tique

        age!(mapa, centro, blocos, campo, bloco, lobo, vivos_sem_foge(blocos, onda), alvos, luz, mundo, minuto, agora)
      end
      onda
    end

    def age!(mapa, centro, blocos, campo, bloco, lobo, lutando, alvos, luz, mundo, minuto, agora)
      regra = Matilha::REGRA
      tique = (agora.to_f / 5).floor
      if foge?(lobo, lutando)
        origem = [lobo['casa_col'], lobo['casa_lin']]
        caminho = caminho_ate(campo, blocos, [lobo['col'], lobo['lin']], origem, ao_lado: true, ocupadas: ocupadas(blocos, lobo, alvos))
        chegou = caminho.last && Caca.distancia(*caminho.last, *origem) <= 1
        # sem caminho de fuga (acuado), o lobo luta; com caminho, corre e some ao chegar à origem
        if chegou
          return CacaNoMundo.grava!(bloco, bloco.objetos.reject { |o| o['id'] == lobo['id'] }, nil) if caminho.size - 1 <= regra.fetch('passo_cel')

          return anda!(blocos, bloco, lobo, caminho, minuto, tique)
        end
      end

      perto = alvos.select { |s| Caca.distancia(lobo['col'], lobo['lin'], s.posicao['col'], s.posicao['lin']) <= regra.fetch('faro_cel') }
      fora_da_luz = perto.reject { |s| luz.call(s.posicao['col'], s.posicao['lin']) }
      ao_lado = fora_da_luz.select { |s| a_um_passo?(lobo, s.posicao) }.min_by(&:id)
      return Matilha.morde!(bloco, lobo, ao_lado, mundo, minuto, agora) if ao_lado

      alvo = (fora_da_luz.presence || perto).min_by { |s| [Caca.distancia(lobo['col'], lobo['lin'], s.posicao['col'], s.posicao['lin']), s.id] }
      destino = alvo ? [alvo.posicao['col'], alvo.posicao['lin']] : [centro['col'], centro['lin']]
      caminho = caminho_ate(campo, blocos, [lobo['col'], lobo['lin']], destino, ao_lado: true, ocupadas: ocupadas(blocos, lobo, alvos))
      anda!(blocos, bloco, lobo, caminho, minuto, tique)
    end

    # o lobo derrotado se retira (≤ 25% dos PV, pelo máximo dele); o líder só quando ninguém mais luta
    def foge?(lobo, lutando)
      maximo = lobo['pv_max'] || Matilha::REGRA.fetch('pv')
      return false unless lobo['pv'] * 100 <= maximo * Matilha::REGRA.fetch('fuga_pv_pct')

      !lobo['lider'] || (lutando - [lobo['id']]).empty?
    end

    # os ids dos lobos que ainda lutam (vivos e acima da fuga)
    def vivos_sem_foge(blocos, onda)
      lobos_da_onda(blocos, onda).filter_map do |_, l|
        next unless l['estado'] == 'vivo'

        maximo = l['pv_max'] || Matilha::REGRA.fetch('pv')
        l['id'] unless l['pv'] * 100 <= maximo * Matilha::REGRA.fetch('fuga_pv_pct')
      end
    end

    def a_um_passo?(lobo, posicao)
      (lobo['col'] - posicao['col']).abs + (lobo['lin'] - posicao['lin']).abs == 1
    end

    # anda até `passo_cel` células do caminho (parando diante de quem ocupa a célula) e grava no bloco certo
    def anda!(blocos, bloco, lobo, caminho, minuto, tique)
      passos = caminho.drop(1).first(Matilha::REGRA.fetch('passo_cel'))
      return CacaNoMundo.grava!(bloco, CacaNoMundo.troca(bloco.objetos, lobo.merge('tique_em' => tique)), nil) if passos.empty?

      ocupado = blocos.flat_map(&:objetos).select { |o| o['tipo'] == MapaBloco::BICHO && o['id'] != lobo['id'] }
                      .to_set { |o| [o['col'], o['lin']] }
      ate = passos.take_while { |c| !ocupado.include?(c) }
      return CacaNoMundo.grava!(bloco, CacaNoMundo.troca(bloco.objetos, lobo.merge('tique_em' => tique)), nil) if ate.empty?

      col, lin = ate.last
      antes = ate.size > 1 ? ate[-2] : [lobo['col'], lobo['lin']]
      virado = if (col - antes[0]).abs >= (lin - antes[1]).abs then col > antes[0] ? 'l' : 'o'
               else lin > antes[1] ? 's' : 'n'
               end
      novo = lobo.merge('col' => col, 'lin' => lin, 'virado' => virado, 'fugiu_em' => minuto, 'tique_em' => tique)
      destino = blocos.find { |b| b.tem_a_celula?(col, lin) }
      if destino.nil? || destino.id == bloco.id
        CacaNoMundo.grava!(bloco, CacaNoMundo.troca(bloco.objetos, novo), nil)
      else
        CacaNoMundo.grava!(bloco, bloco.objetos.reject { |o| o['id'] == lobo['id'] }, nil)
        CacaNoMundo.grava!(destino, destino.objetos + [novo], nil)
      end
    end

    # --- o chão e o caminho ---

    # As células por onde um lobo passa: terreno livre (como o `livre?` da recursos) e sem objeto parado. Só o portão
    # ABERTO deixa passar; a pegada de peça (a casa) bloqueia inteira. O bicho é dinâmico: fica fora daqui.
    def campo_dos(blocos)
      passa = Set.new
      blocos.each do |b|
        g = Servidores::Recursos.grades(b)
        b.linhas.times do |y|
          b.colunas.times do |x|
            i = y * b.colunas + x
            livre = g['colisao'].getbyte(i).to_i.zero? && g['agua'].getbyte(i).to_i.zero? &&
                    g['via'].getbyte(i).to_i.zero? && (g['nivel'].getbyte(i).to_i & MapaBloco::FALESIA).zero?
            passa << [b.bc * MapaBloco::LADO + x, b.bl * MapaBloco::LADO + y] if livre
          end
        end
      end
      blocos.each do |b|
        b.objetos.each do |o|
          next if o['tipo'] == MapaBloco::BICHO
          next if o['peca'] == Palicada::PORTAO && o['aberto'] == true

          if o['tipo'] == MapaBloco::PECA && (o['colunas'].to_i > 1 || o['linhas'].to_i > 1)
            (o['col']..o['col'] + o['colunas'].to_i - 1).each do |c|
              (o['lin'] - o['linhas'].to_i + 1..o['lin']).each { |l| passa.delete([c, l]) }
            end
          end
          passa.delete([o['col'], o['lin']])
        end
      end
      passa
    end

    def ocupadas(blocos, lobo, alvos)
      outros = blocos.flat_map(&:objetos).select { |o| o['tipo'] == MapaBloco::BICHO && o['id'] != lobo['id'] }
                     .to_set { |o| [o['col'], o['lin']] }
      outros.merge(alvos.map { |s| [s.posicao['col'], s.posicao['lin']] })
    end

    # A busca em largura (4 vizinhas) do lobo até uma célula ao lado do destino (ou a ele); sem caminho, até a célula
    # alcançável mais perto. → [[col, lin], …] com a célula do lobo na frente
    def caminho_ate(campo, _blocos, de, destino, ao_lado:, ocupadas: Set.new)
      anterior = { de => nil }
      fila = [de]
      melhor = de
      melhor_d = distancia_do_destino(de, destino)
      until fila.empty?
        atual = fila.shift
        d = distancia_do_destino(atual, destino)
        chegou = ao_lado ? (atual[0] - destino[0]).abs + (atual[1] - destino[1]).abs <= 1 : d.zero?
        return remonta(anterior, atual) if chegou
        (melhor = atual; melhor_d = d) if d < melhor_d

        VIZINHAS.each do |dc, dl|
          prox = [atual[0] + dc, atual[1] + dl]
          next if anterior.key?(prox) || !campo.include?(prox) || ocupadas.include?(prox)

          anterior[prox] = atual
          fila << prox
        end
      end
      remonta(anterior, melhor)
    end

    def distancia_do_destino(a, b)
      Caca.distancia(a[0], a[1], b[0], b[1])
    end

    def remonta(anterior, fim)
      caminho = [fim]
      caminho.unshift(anterior[caminho.first]) while anterior[caminho.first]
      caminho
    end

    # --- o fim ---

    def jogador_morto?(vila, onda)
      vila.sobreviventes.where('pv = 0 AND morto_em IS NOT NULL AND morto_em >= ?', onda['inicio']).exists?
    end

    # VITÓRIA: grava `primeira_defesa_em`; as peles dos abatidos vão para o Bruno (o contador `peles` do morador)
    def vence!(mapa, centro, minuto, abatidos, onda)
      moradores = centro.fetch('moradores', []).map do |m|
        m['id'] == 'bruno' && abatidos.positive? ? m.merge('peles' => m['peles'].to_i + abatidos) : m
      end
      resumo = { 'em' => minuto, 'online' => onda['online'], 'total' => onda['ids'].size, 'abatidos' => abatidos,
                 'fugidos' => onda['ids'].size - abatidos }
      grava_vila!(mapa, centro.merge('moradores' => moradores, 'primeira_defesa_em' => minuto, 'ultima_onda' => resumo),
                  'onda' => nil)
      nil
    end

    # DERROTA: a matilha vai embora (os vivos saem), quebra 1 trecho, leva a carne e 1 morador cai; a onda volta na noite seguinte
    def perde!(mapa, centro, blocos, vivos, minuto, motivo)
      referencia = vivos.min_by { |_, l| [l['lider'] ? 0 : 1, l['id']] }&.last
      ponto = referencia ? [referencia['col'], referencia['lin']] : [centro['col'], centro['lin']]
      vivos.each { |b, l| CacaNoMundo.grava!(b, b.objetos.reject { |o| o['id'] == l['id'] }, nil) }

      quebrado = quebra_um_trecho!(blocos, ponto)
      Rails.logger.warn("[defesa] o mapa #{mapa.id} não tem depósito: a matilha não levou carne") # o depósito é de uma fase futura
      ponto_da_brecha = quebrado || portao_aberto(blocos) || ponto
      caido = derruba_um_morador!(mapa, ponto_da_brecha, minuto)
      derrota = { 'em' => minuto, 'motivo' => motivo, 'carne' => 'sem_deposito', 'trecho' => quebrado&.then { |c, l, resistiu| { 'col' => c, 'lin' => l }.merge(resistiu ? { 'resistiu' => true } : {}) },
                  'morador' => caido }
      atual = mapa.recursos.fetch('vila_da_coluna')
      grava_vila!(mapa, atual.merge('ultima_perdida_em' => minuto, 'ultima_derrota' => derrota), 'onda' => nil)
      nil
    end

    # tira o trecho de paliçada mais perto do ponto → [col, lin, resistiu] ou nil sem trecho. A paliçada REFORÇADA (R7) vale
    # como o trecho, mas com `resiste` > 1 aguenta a derrota: perde 1 de resistência e fica de pé (`resistiu` true)
    def quebra_um_trecho!(blocos, ponto)
      candidatos = blocos.flat_map do |b|
        b.objetos.filter_map do |o|
          [b, o] if o['tipo'] == MapaBloco::PECA && [Palicada::TRECHO, Palicada::REFORCADA].include?(o['peca'])
        end
      end
      bloco, trecho = candidatos.min_by { |_, o| [Caca.distancia(o['col'], o['lin'], ponto[0], ponto[1]), o['lin'], o['col']] }
      return nil unless trecho

      if trecho['peca'] == Palicada::REFORCADA && trecho['resiste'].to_i > 1
        novo = trecho.merge('resiste' => trecho['resiste'].to_i - 1)
        CacaNoMundo.grava!(bloco, bloco.objetos.map { |o| o['id'] == trecho['id'] ? novo : o }, nil)
        return [trecho['col'], trecho['lin'], true]
      end

      CacaNoMundo.grava!(bloco, bloco.objetos.reject { |o| o['id'] == trecho['id'] }, nil)
      [trecho['col'], trecho['lin'], false]
    end

    def portao_aberto(blocos)
      portao = blocos.flat_map(&:objetos).find { |o| o['peca'] == Palicada::PORTAO && o['aberto'] == true }
      portao && [portao['col'], portao['lin']]
    end

    # o morador `morando`/`trabalhando` com a porta mais perto da brecha cai → o id, ou nil sem candidato
    def derruba_um_morador!(mapa, ponto, minuto)
      vila = mapa.recursos.fetch('vila_da_coluna')
      candidato = vila.fetch('moradores', []).select { |m| %w[morando trabalhando].include?(m['estado']) }.min_by do |m|
        porta = vila.fetch('casas').fetch(m['casa'].to_i).fetch('porta')
        [Caca.distancia(porta['col'], porta['lin'], ponto[0], ponto[1]), m['casa'].to_i]
      end
      return nil unless candidato

      Servidores::Moradores.cai!(mapa, candidato['id'], minuto: minuto)
      candidato['id']
    end

    # --- internos ---

    def regiao(mapa, vila)
      mapa.garante_blocos!(Servidores::Recursos.blocos_do_raio(mapa, vila['col'], vila['lin'], RAIO))
      Matilha.blocos_perto(mapa, vila['col'], vila['lin'], RAIO)
    end

    # → [[bloco, lobo]] da onda (vivos e abatidos)
    def lobos_da_onda(blocos, onda)
      blocos.flat_map do |b|
        b.objetos.filter_map { |o| [b, o] if o['tipo'] == MapaBloco::BICHO && onda['ids'].include?(o['id']) }
      end
    end

    def acha(blocos, id)
      blocos.each do |b|
        lobo = b.objetos.find { |o| o['id'] == id }
        return [b, lobo] if lobo
      end
      nil
    end

    # grava a vila da coluna e as chaves do mapa (nil apaga a chave)
    def grava_vila!(mapa, vila, extras = {})
      recursos = mapa.recursos.merge('vila_da_coluna' => vila)
      extras.each { |k, v| v.nil? ? recursos.delete(k) : recursos[k] = v }
      mapa.update!(recursos: recursos)
    end

    def vila_do(mapa)
      mapa.servidor&.vila || mapa.group&.vila
    end
  end
end
