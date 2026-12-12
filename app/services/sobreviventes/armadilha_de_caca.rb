# frozen_string_literal: true

module Sobreviventes
  # A ARMADILHA DE CAÇA (doc 52 §0.1 e §6, C4 lote C; SRD 5.2.1 p. 97-98). O item `armadilha-de-caca` vira a peça armada no
  # bloco (`Acampamento.coloca!`, o `props.coloca`) e `recolhe!` a devolve ao inventário. Armada, ela marca o evento `armadilha`
  # na agenda (a cada `intervalo_min` minutos de jogo) e o `passo!` (o handler `Mundo::Agenda::Armadilha`) faz o resto:
  #
  # - **armada:** entre coelho, raposa e rato vivos, acordados e com o território cobrindo a célula, um passa com a chance de
  #   1 em `passa_em` (a fonte `hmac` pela chave do passo). Quem passa faz a salvaguarda de DES (o `armadilha.des` da ficha da
  #   espécie) contra a CD 13: passou, nada acontece e a peça segue armada; falhou, 1d4 perfurante e fica PRESO na célula da peça
  #   (`preso: true`, `armadilha: { col, lin }`); o dano que zera os PV deixa a carcaça `abatido` ali (o `Abate` a aceita).
  # - **presa:** uma tentativa de escapar por passo, FOR (Atletismo) CD 13 (o `armadilha.for` da espécie); cada falha dá 1 de
  #   dano. Escapou ou morreu: a peça fica `disparada` (recolher e armar de novo).
  # - **disparada:** não rola mais.
  #
  # A peça guarda `estado`, `bicho_id` (quem foi pego), `passo` (o minuto do último passo que mexeu no bloco) e `ultimo`
  # (`{ minuto, bicho, bicho_id, salva: { dados, total, cd }, dano, escapou, desfecho }`, para o feed da tela). Reprocessar o
  # passo dá o mesmo: os dados são pela chave do evento (`Dados::Rola`) e o que já mexeu no bloco devolve o `ultimo`.
  # As travas: os blocos do raio em ordem de id (a ordem de sempre), como o `trava_o_bicho!`.
  module ArmadilhaDeCaca
    module_function

    Recusa = Caca::Recusa
    PECA = 'armadilha_de_caca'
    ITEM = 'armadilha-de-caca'
    TIPO = 'armadilha'
    CONFIG = Caca::CONFIG.fetch('armadilha').freeze
    ESPECIES = CONFIG.fetch('especies').freeze
    INTERVALO = CONFIG.fetch('intervalo_min')
    SALVA = CONFIG.fetch('salva').freeze
    ESCAPAR = CONFIG.fetch('escapar').freeze

    # ───────────────────────────── armar e recolher ─────────────────────────────

    # Marca o primeiro passo da peça recém-armada (`Acampamento.poe_a_peca!`); a chave é a da geração da peça (`posta_em`).
    def marca!(mundo, mapa, peca, minuto)
      Mundo::Agenda::Marca.call(
        mundo, minuto: minuto + INTERVALO, tipo: TIPO, chave: chave_do_passo(mapa.id, peca, minuto + INTERVALO),
        dados: { 'battle_map_id' => mapa.id, 'peca_id' => peca['id'], 'col' => peca['col'], 'lin' => peca['lin'],
                 'armada_em' => peca['posta_em'] },
      )
    end

    def chave_do_passo(mapa_id, peca, minuto)
      "armadilha:mapa-#{mapa_id}:#{peca['id']}:arma-#{peca['posta_em']}:min-#{minuto}"
    end

    # Recolhe a peça da célula e devolve o item. O preso vivo solta-se (a peça some) e a carcaça fica no chão.
    # → { recolheu: peca, item: }
    def recolhe!(sobrevivente, mapa:, col:, lin:, ator: nil)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        bloco = Acampamento.trava_o_bloco(mapa, col, lin)
        peca = bloco.objetos.find { |o| o['tipo'] == MapaBloco::PECA && o['peca'] == PECA && o['col'] == col && o['lin'] == lin }
        raise Recusa, 'não há armadilha nesta célula' unless peca
        raise Recusa, 'esta armadilha não é sua' unless peca['posta_por'].to_i == sobrevivente.id

        # a carga: o item pesa o mesmo que saiu (a peça já não está no chão para dar o peso de volta)
        ColetaNoMundo.cabe!(sobrevivente, Inventario.peso_g(ITEM => 1))
        objetos = bloco.objetos.reject { |o| o['id'] == peca['id'] }.map do |o|
          o['id'] == peca['bicho_id'] && o['preso'] ? solta(o) : o
        end
        CacaNoMundo.grava!(bloco, objetos, ator)
        Inventario.adiciona!(sobrevivente, ITEM => 1)
        { recolheu: peca, item: ITEM }
      end
    end

    # ───────────────────────────── o passo da agenda ─────────────────────────────

    # → o resultado do evento (Hash de strings). Marca o próximo passo enquanto a peça segue armada ou com preso.
    def passo!(evento)
      dados = evento.dados
      base = { 'battle_map_id' => dados['battle_map_id'], 'peca_id' => dados['peca_id'], 'minuto' => evento.minuto }
      mapa = BattleMap.find_by(id: dados['battle_map_id'])
      return base.merge('ignorado' => 'sem_mapa') unless mapa

      col, lin = dados.values_at('col', 'lin')
      raio = alcance
      pares = Servidores::Recursos.blocos_do_raio(mapa, col, lin, raio)
      mapa.garante_blocos!(pares)
      blocos = mapa.mapa_blocos.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq).order(:id).lock.to_a
      pe = blocos.find { |b| b.tem_a_celula?(col, lin) }
      peca = pe&.objetos&.find { |o| o['id'] == dados['peca_id'] && o['tipo'] == MapaBloco::PECA && o['peca'] == PECA }
      return base.merge('ignorado' => 'recolhida') unless peca && peca['posta_em'] == dados['armada_em']
      return jogado(peca, evento, base) if peca['passo'].to_i >= evento.minuto
      return base.merge('ignorado' => 'disparada') if peca['estado'] == 'disparada'

      resultado = peca['estado'] == 'presa' ? tenta_escapar(mapa, blocos, pe, peca, evento, base) : tenta_pegar(mapa, blocos, pe, peca, evento, base)
      segue = %w[armada presa].include?(resultado.fetch('estado'))
      marca!(evento.mundo, mapa, peca, evento.minuto) if segue
      resultado
    end

    # o passo que já mexeu no bloco: devolve o mesmo resultado, e o próximo (a mesma chave) segue marcado
    def jogado(peca, evento, base)
      ultimo = peca['ultimo']
      return base.merge('ignorado' => 'velho') unless ultimo.is_a?(Hash) && ultimo['minuto'] == evento.minuto

      ultimo.merge('battle_map_id' => base['battle_map_id'], 'peca_id' => base['peca_id'], 'estado' => peca['estado'], 'passo' => ultimo['desfecho'])
    end

    def tenta_pegar(mapa, blocos, pe, peca, evento, base)
      chave = chave_do_passo(mapa.id, peca, evento.minuto)
      candidatos = candidatos(mapa, blocos, peca, evento.minuto)
      return base.merge('estado' => 'armada', 'passo' => 'sem_bicho') if candidatos.empty?

      contexto = contexto(evento, mapa, peca)
      passa = Dados::Rola.call(expressao: "1d#{CONFIG.fetch('passa_em')}", chave: "#{chave}:passa", fonte: :hmac, contexto: contexto)
      return base.merge('estado' => 'armada', 'passo' => 'nao_passou', 'candidatos' => candidatos.size) unless passa.total == 1

      qual = candidatos.size == 1 ? 0 : Dados::Rola.call(expressao: "1d#{candidatos.size}", chave: "#{chave}:qual", fonte: :hmac,
                                                           contexto: contexto).total - 1
      bicho, origem = candidatos.fetch(qual)
      ficha = Caca.especie(bicho['especie']).fetch('armadilha')
      salva = Dados::Teste.call(chave: "#{chave}:salva", atributo: Sobrevivente.modificador(ficha.fetch(SALVA.fetch('atributo'))),
                                cd: SALVA.fetch('cd'), fonte: :hmac, contexto: contexto)
      resumo = { 'dados' => salva.dados.first.fetch('rolagens'), 'total' => salva.total, 'cd' => SALVA.fetch('cd') }
      if salva.detalhe['sucesso']
        return base.merge('estado' => 'armada', 'passo' => 'salvou', 'bicho' => bicho['especie'], 'especie' => bicho['especie'], 'bicho_id' => bicho['id'], 'salva' => resumo)
      end

      dano = Dados::Rola.call(expressao: CONFIG.fetch('dano'), chave: "#{chave}:dano", fonte: :hmac, contexto: contexto).total
      pv = [bicho['pv'] - dano, 0].max
      novo = bicho.merge('col' => peca['col'], 'lin' => peca['lin'], 'pv' => pv)
      novo = pv.zero? ? solta(novo).merge('estado' => 'abatido') : novo.merge('preso' => true, 'armadilha' => { 'col' => peca['col'], 'lin' => peca['lin'] })
      estado = pv.zero? ? 'disparada' : 'presa'
      ultimo = { 'minuto' => evento.minuto, 'bicho' => bicho['especie'], 'especie' => bicho['especie'], 'bicho_id' => bicho['id'], 'salva' => resumo, 'dano' => dano,
                 'escapou' => false, 'morreu' => pv.zero?, 'desfecho' => pv.zero? ? 'morreu' : 'preso' }
      grava_passo!(blocos, pe, origem, peca, bicho, novo, estado, ultimo)
      base.merge(ultimo).merge('estado' => estado, 'passo' => ultimo['desfecho'])
    end

    def tenta_escapar(mapa, blocos, pe, peca, evento, base)
      bicho = pe.objetos.find { |o| o['id'] == peca['bicho_id'] }
      unless bicho && bicho['estado'] == 'vivo' && bicho['preso']
        # o preso já não está (o herói o abateu, ou se foi): a peça fica disparada
        ultimo = (peca['ultimo'] || {}).merge('minuto' => evento.minuto, 'desfecho' => 'sem_preso')
        grava_passo!(blocos, pe, pe, peca, bicho, bicho, 'disparada', ultimo)
        return base.merge(ultimo).merge('estado' => 'disparada', 'passo' => 'sem_preso')
      end

      chave = chave_do_passo(mapa.id, peca, evento.minuto)
      contexto = contexto(evento, mapa, peca)
      ficha = Caca.especie(bicho['especie']).fetch('armadilha')
      teste = Dados::Teste.call(chave: "#{chave}:escapa", atributo: Sobrevivente.modificador(ficha.fetch(ESCAPAR.fetch('atributo'))),
                                cd: ESCAPAR.fetch('cd'), fonte: :hmac, contexto: contexto)
      resumo = { 'dados' => teste.dados.first.fetch('rolagens'), 'total' => teste.total, 'cd' => ESCAPAR.fetch('cd') }
      if teste.detalhe['sucesso']
        novo = solta(bicho).merge('fugiu_em' => evento.minuto)
        ultimo = { 'minuto' => evento.minuto, 'bicho' => bicho['especie'], 'especie' => bicho['especie'], 'bicho_id' => bicho['id'], 'salva' => peca.dig('ultimo', 'salva'),
                   'escapar' => resumo, 'dano' => 0, 'escapou' => true, 'morreu' => false, 'desfecho' => 'escapou' }
        estado = 'disparada'
      else
        dano = ESCAPAR.fetch('dano_por_falha')
        pv = [bicho['pv'] - dano, 0].max
        novo = bicho.merge('pv' => pv)
        novo = solta(novo).merge('estado' => 'abatido') if pv.zero?
        estado = pv.zero? ? 'disparada' : 'presa'
        ultimo = { 'minuto' => evento.minuto, 'bicho' => bicho['especie'], 'especie' => bicho['especie'], 'bicho_id' => bicho['id'], 'salva' => peca.dig('ultimo', 'salva'),
                   'escapar' => resumo, 'dano' => dano, 'escapou' => false, 'morreu' => pv.zero?, 'desfecho' => pv.zero? ? 'morreu' : 'preso' }
      end
      grava_passo!(blocos, pe, pe, peca, bicho, novo, estado, ultimo)
      base.merge(ultimo).merge('estado' => estado, 'passo' => ultimo['desfecho'])
    end

    # ───────────────────────────── os detalhes ─────────────────────────────

    # o alcance da caixa de blocos: o maior território das espécies que caem + a toca
    def alcance
      maior = ESPECIES.map { |e| Caca.especie(e).dig('territorio', 'raio_cel').to_i }.max
      maior + Servidores::Fauna::RAIO_DA_TOCA
    end

    # os bichos que podem cair: [[bicho, bloco]], por id. Vivo, solto, à vista (o índice cabe no `quantos`, sem hibernar), acordado
    # agora e com o território cobrindo a célula da peça (o do anel, sem território, vale pelo próprio lugar)
    def candidatos(mapa, blocos, peca, minuto)
      semente = mapa.semente.to_i
      col, lin = peca.values_at('col', 'lin')
      achados = blocos.flat_map do |bloco|
        bloco.objetos.select { |o| o['tipo'] == MapaBloco::BICHO && ESPECIES.include?(o['especie']) && o['estado'] == 'vivo' && !o['preso'] }
             .select { |o| cobre?(o, semente, col, lin, minuto) }.map { |o| [o, bloco] }
      end
      achados.sort_by { |o, _| o['id'] }
    end

    def cobre?(bicho, semente, col, lin, minuto)
      raio = Caca.especie(bicho['especie']).dig('territorio', 'raio_cel').to_i
      t = bicho['territorio']
      gx, gy = t.is_a?(Array) && t.size == 2 ? t : [0, 0]
      return false unless PopulacaoDaFauna.populacao(bicho['especie'], gx, gy, semente, minuto)['acordado']
      return false unless PopulacaoDaFauna.a_vista?(bicho, semente, minuto)

      centro = t.is_a?(Array) && t.size == 2 ? PopulacaoDaFauna.candidato(bicho['especie'], gx, gy, semente) : bicho.values_at('casa_col', 'casa_lin')
      Caca.distancia(col, lin, centro[0].to_i, centro[1].to_i) <= raio
    end

    # o bicho que sai da armadilha (solto ou morto): sem as marcas de preso
    def solta(bicho)
      bicho.except('preso', 'armadilha')
    end

    # Grava o passo: o bicho (do bloco de origem para o do pé da peça) e a peça com o estado novo, `passo` e `ultimo`.
    def grava_passo!(blocos, pe, origem, peca, antigo, novo, estado, ultimo)
      nova_peca = peca.merge('estado' => estado, 'bicho_id' => (novo || antigo)&.fetch('id'), 'passo' => ultimo['minuto'], 'ultimo' => ultimo)
      objetos_do_pe = pe.objetos.map { |o| o['id'] == peca['id'] ? nova_peca : o }
      if origem.id == pe.id
        objetos_do_pe = objetos_do_pe.map { |o| novo && o['id'] == novo['id'] ? novo : o }
      else
        CacaNoMundo.grava!(origem, origem.objetos.reject { |o| o['id'] == antigo['id'] }, nil)
        objetos_do_pe += [novo]
      end
      CacaNoMundo.grava!(pe, objetos_do_pe, nil)
    end

    def contexto(evento, mapa, peca)
      { 'mundo_id' => evento.mundo_id, 'agenda_id' => evento.id, 'mapa_id' => mapa.id, 'peca_id' => peca['id'], 'minuto' => evento.minuto,
        'causa' => 'armadilha' }
    end

    def de_pe!(sobrevivente)
      raise Recusa, 'o sobrevivente não está de pé' unless Saude.de_pe?(sobrevivente)
    end
  end
end
