# frozen_string_literal: true

module Servidores
  # O COMBATE COMPARTILHADO (doc 28, MW5): o encontro mora no servidor, com UM anfitrião (a conta que o abriu). O motor do
  # combate segue no cliente do anfitrião (`jogo/combate/motorDoCombate.ts`, puro); o servidor guarda a ordem: a versão
  # (`v`, de 1 em 1), o estado compacto depois de cada passo, a SEMENTE dos dados e quantos dados já saíram (`dados`).
  # O dado n de um encontro é sempre o mesmo (`dadoDaSemente(semente, n, lados)` no cliente): todas as telas mostram o
  # mesmo d20, e quem assume o anfitrião segue da mesma conta.
  #
  # - abre: a conta vira anfitriã; os outros entram pelo `entra` (quem estiver no mesmo mapa; o default da mesa no doc 28).
  # - passo: só o anfitrião, com o `v` que ele viu; o servidor sobe o `v`, guarda o estado e publica o `combate`.
  # - intencao: qualquer participante pede a ação dele; o anfitrião aplica no motor e manda o passo.
  # - pulso: o anfitrião vivo; sem pulso nem passo por `FALHA_S`, outro participante `assume` (a rodada continua do estado).
  # - fim: o anfitrião fecha; as mortas que ele diz são conferidas contra o último estado guardado (o saque e o XP só
  #   das que o servidor viu mortas).
  #
  # 15/12 (estudo "Dimraeth - Rede e multiplayer"):
  # - M-05: todo leia-modifica-grava passa pela TRAVA do encontro (`Eventos::Armazem.com_trava`): um `passo` e um `assume`
  #   ao mesmo tempo não passam ambos pela checagem do `v` (os workers do Puma corriam). A trava ocupada vira 409.
  # - M-08: o encontro vence em `VALIDADE_S` sem gravação (o pulso de 5 s renova); o anfitrião que fechou a aba sem `fim`
  #   não deixa mais o encontro 1 h no Redis. O índice dos abertos dura mais (o vencido some ao ler).
  # - M-07 (o MW5b): a `intencao` é a vez do herói convidado (`entra`, `ataca`, `anda`, `passa`; `jogo/mundo/convidadoNaLuta.ts`):
  #   o servidor confere o tipo e o tamanho e a leva ao anfitrião, que a aplica no motor; a troca automática do anfitrião é
  #   o mesmo `assume` (o cliente o pede sozinho, escalonado pela ordem dos participantes).
  module Encontros
    VALIDADE_S = 180
    VALIDADE_DO_INDICE_S = 3600
    ESPERA_DA_TRAVA_S = 3
    FALHA_S = 15
    BYTES_DO_ESTADO = 12_000
    BYTES_DA_INTENCAO = 2_000
    INTENCOES = %w[entra ataca anda passa].freeze

    class Recusa < StandardError
      attr_reader :status, :extra

      # `extra`: o que vai junto do `errors` na resposta (doc 56 Fase 2: o 409 do passo leva a conjura que já valeu)
      def initialize(msg, status = :unprocessable_entity, extra = {})
        super(msg)
        @status = status
        @extra = extra
      end
    end

    # doc 56 Fase 2: o pedido da conjura (o recibo do cliente; o mesmo pedido de novo devolve a mesma resolução)
    TAMANHO_DO_PEDIDO = 48

    module_function

    ID_DA_CACA = /\A[A-Za-z0-9_-]{1,40}\z/
    MAPA = /\A(mundo|area:[a-z0-9][a-z0-9-]{0,63})\z/

    def abre!(servidor, conta, battle_map_id:, estado:, mapa: 'mundo', caca: nil, agora: Time.current)
      confere_estado!(estado)
      mapa = mapa.presence || 'mundo'
      raise Recusa, "mapa inválido: #{mapa}" unless MAPA.match?(mapa)

      e = { 'id' => SecureRandom.hex(6), 'servidor_id' => servidor.id, 'battle_map_id' => battle_map_id.presence&.to_i, 'mapa' => mapa,
            'anfitriao' => conta.id, 'participantes' => [conta.id], 'semente' => SecureRandom.random_number(2**31),
            'v' => 1, 'dados' => 0, 'estado' => estado, 'vivo_em' => agora.to_f, 'aberto_em' => agora.to_f }
      anota_o_hp!(e, estado)
      # (C6.2f, E1) o encontro da caça que este combate continua: a `volta` da caça devolve o id do MW5 e o cliente o retoma
      e['caca'] = caca.to_s if caca.present? && ID_DA_CACA.match?(caca.to_s)
      grava!(e)
      indice!(servidor.id) { |ids| (ids + [e['id']]).uniq }
      publica!(e, 'abre', conta)
      e
    end

    def le(servidor, id)
      bruto = Eventos::Armazem.get(chave(servidor.id, id))
      bruto && JSON.parse(bruto)
    end

    def le!(servidor, id)
      le(servidor, id) || raise(Recusa.new('encontro não existe', :not_found))
    end

    def entra!(servidor, conta, id)
      trava(servidor, id) do
        e = le!(servidor, id)
        return e if e['participantes'].include?(conta.id)

        e['participantes'] << conta.id
        grava!(e)
        publica!(e, 'entra', conta)
        e
      end
    end

    # `conjura_pendente` (doc 56 Fase 2): o pedido da conjura que o anfitrião deu por perdida (a rede caiu sem resposta). Se
    # ela VALEU aqui, o passo é recusado (409) com a conjura junto: o anfitrião aplica o que o servidor resolveu e manda de novo.
    def passo!(servidor, conta, id, v:, estado:, dados:, eventos: [], conjura_pendente: nil, agora: Time.current)
      trava(servidor, id) do
        e = le!(servidor, id)
        raise Recusa.new('só o anfitrião manda o passo', :forbidden) unless e['anfitriao'] == conta.id

        feita = e['ultima_conjura']
        if conjura_pendente.present? && feita.is_a?(Hash) && feita['pedido'] == conjura_pendente.to_s
          raise Recusa.new('a conjura pendente valeu no servidor: aplique e mande o passo de novo', :conflict,
                           conjura: feita, encontro: para_api(e))
        end
        unless v.to_i == e['v']
          raise Recusa.new("versão #{v} fora da vez (o encontro está na #{e['v']})", :conflict, encontro: para_api(e))
        end
        raise Recusa.new('os dados não voltam') if dados.to_i < e['dados']

        confere_estado!(estado)
        estado = com_as_zonas(estado, e['estado'])
        e.merge!('v' => e['v'] + 1, 'estado' => estado, 'dados' => dados.to_i, 'vivo_em' => agora.to_f)
        anota_o_hp!(e, estado)
        grava!(e)
        publica!(e, 'passo', conta, eventos: Array(eventos).last(8))
        e
      end
    end

    def intencao!(servidor, conta, id, intencao)
      raise Recusa, 'intenção inválida' unless intencao.is_a?(Hash) && INTENCOES.include?(intencao['tipo'].to_s)
      raise Recusa, 'intenção grande demais' if intencao.to_json.bytesize > BYTES_DA_INTENCAO

      e = le!(servidor, id)
      raise Recusa.new('fora do encontro', :forbidden) unless e['participantes'].include?(conta.id)

      Eventos.publica(servidor, 'combate_intencao', { encontro_id: e['id'], de: conta.id, intencao: intencao }, conta: conta,
                                                                                                         mapa: e['mapa'] || 'mundo')
      e
    end

    def pulso!(servidor, conta, id, agora: Time.current)
      trava(servidor, id) do
        e = le!(servidor, id)
        raise Recusa.new('só o anfitrião', :forbidden) unless e['anfitriao'] == conta.id

        e['vivo_em'] = agora.to_f
        grava!(e)
        e
      end
    end

    # A MAGIA PELO NÚCLEO DAS REGRAS (doc 56): o anfitrião manda o retrato que o motor dele montou (`entrada`, a do
    # `esquema.ts`, sem os dados); o servidor confere o retrato contra o último estado guardado (os ids, os PV, a CA),
    # roda o núcleo com a SEMENTE do encontro a partir do contador (`dados`) e avança o contador pelo que saiu.
    #
    # Fase 2 — o servidor é a AUTORIDADE:
    # - APLICA o resultado no estado guardado (`aplica_no_estado!`: os PV, a morte do NPC, os status do núcleo, a
    #   concentração, a zona) e SOBE o `v`: o próximo passo do anfitrião vem com o `v` novo;
    # - com `livro` (`{ circulo?, pacto?, sheet_id? }`), GASTA o espaço no livro do sobrevivente da conta
    #   (`Sobreviventes::LivroDeEspacos`, o recibo `conjura-<pedido>`): confere ANTES de rolar, gasta DEPOIS da regra dizer sim;
    # - `pedido` (o recibo do cliente): o mesmo pedido de novo devolve a MESMA resolução, sem rolar nem gastar outra vez
    #   (o reenvio depois da rede cair é seguro). Sem `pedido`, cada chamada é uma conjura.
    def conjura!(servidor, conta, id, v:, entrada:, pedido: nil, livro: nil, agora: Time.current)
      trava(servidor, id) do
        e = le!(servidor, id)
        raise Recusa.new('só o anfitrião conjura pelo servidor', :forbidden) unless e['anfitriao'] == conta.id

        pedido = pedido_valido!(pedido)
        feita = e['ultima_conjura']
        if pedido && feita.is_a?(Hash) && feita['pedido'] == pedido
          return { encontro: e, resolucao: feita['resolucao'], livro: feita['livro'], repetida: true }
        end
        unless v.to_i == e['v']
          raise Recusa.new("versão #{v} fora da vez (o encontro está na #{e['v']})", :conflict, encontro: para_api(e))
        end
        raise Recusa, 'entrada da magia ausente' unless entrada.is_a?(Hash)
        raise Recusa, 'entrada da magia grande demais' if entrada.to_json.bytesize > BYTES_DO_ESTADO

        confere_retrato!(e['estado'], entrada)
        gasto = livro_da_conjura!(servidor, conta, livro, entrada)
        saida = Regras::Magias.conjura(entrada.except('dados').merge('dados' => { 'semente' => e['semente'], 'inicio' => e['dados'] }))
        recusa = Array(saida['eventos']).find { |ev| ev['tipo'] == 'recusa' }
        raise Recusa, recusa['motivo'] if recusa

        livro_depois = gasto && gasta_no_livro!(gasto, saida, pedido)
        aplica_no_estado!(e['estado'], saida)
        resolucao = saida.slice('eventos', 'dados')
        e.merge!('v' => e['v'] + 1, 'dados' => e['dados'] + saida.dig('dados', 'usados').to_i, 'vivo_em' => agora.to_f)
        e['ultima_conjura'] = { 'pedido' => pedido, 'v' => e['v'], 'resolucao' => resolucao, 'livro' => livro_depois }.compact if pedido
        grava!(e)
        publica!(e, 'conjura', conta, eventos: saida['eventos'])
        { encontro: e, resolucao: resolucao, livro: livro_depois }
      end
    end

    def pedido_valido!(pedido)
      return nil if pedido.blank?

      pedido = pedido.to_s
      raise Recusa, "pedido deve ter até #{TAMANHO_DO_PEDIDO} caracteres" if pedido.length > TAMANHO_DO_PEDIDO

      pedido
    end

    # o livro do sobrevivente da conta NESTE servidor, conferido antes de rolar: → { sobrevivente, sheet, circulo, pacto } ou nil
    # (sem `livro`, ou truque: o servidor não gasta)
    def livro_da_conjura!(servidor, conta, livro, entrada)
      return nil unless livro.is_a?(Hash)

      circulo = (livro['circulo'] || entrada['circulo']).to_i
      return nil unless circulo.positive?

      sobrevivente = servidor.vila&.sobreviventes&.find_by(user_id: conta.id)
      raise Recusa, 'o livro de espaços pede o sobrevivente desta conta no servidor' unless sobrevivente

      pacto = livro['pacto'].to_s == 'true'
      sheet = ficha_do_livro!(sobrevivente, conta, livro['sheet_id'])
      Sobreviventes::LivroDeEspacos.confere!(sobrevivente, sheet, circulo, pacto: pacto)
      { sobrevivente: sobrevivente, sheet: sheet, circulo: circulo, pacto: pacto }
    rescue Sobreviventes::Caca::Recusa => err
      raise Recusa, err.message
    rescue Sobreviventes::Patrulheiro::FichaNaoAchada => err
      raise Recusa.new(err.message, :forbidden)
    end

    # a ficha que amarra o livro (como o `GroupMagiasController#ficha_a_usar`): a `sheet_id`, se veio; senão a já amarrada
    def ficha_do_livro!(sobrevivente, conta, sheet_id)
      if sheet_id.present?
        return Sobreviventes::Patrulheiro.amarra!(sobrevivente, Sobreviventes::Patrulheiro.ficha!(conta, sheet_id))
      end

      id = (sobrevivente.tutorial || {})['ficha_da_caca']
      id && Sheet.find_by(id: id)
    end

    # gasta o espaço que a conjuração custou (o `custo.espaco` do evento `conjuracao`); → o estado do livro (o do GET vila/magias)
    def gasta_no_livro!(gasto, saida, pedido)
      conj = Array(saida['eventos']).find { |ev| ev['tipo'] == 'conjuracao' }
      return nil unless conj && conj['circulo'].to_i.positive? && conj.dig('custo', 'espaco').to_i.positive?

      chave = pedido ? "conjura-#{pedido}"[0, Sobreviventes::LivroDeEspacos::TAMANHO_DA_CHAVE] : nil
      Sobreviventes::LivroDeEspacos.gasta!(gasto[:sobrevivente], sheet: gasto[:sheet], circulo: conj['circulo'].to_i,
                                                                  pacto: gasto[:pacto], chave: chave)
                                   .merge(ficha_id: (gasto[:sobrevivente].reload.tutorial || {})['ficha_da_caca'])
    rescue Sobreviventes::Caca::Recusa => err
      raise Recusa, err.message
    end

    # o resultado do núcleo no ESTADO GUARDADO (o compacto do `compactaOEstado`): a ficha final de cada combatente
    # (`estadoNovo.fichas`) → `hp`, `isDead` (o NPC a 0; o PC caído segue as regras de morte no motor do anfitrião),
    # `status` (os do núcleo) e `concentracao`; as zonas criadas → `zonas`, e a concentração que acabou leva as zonas dela.
    def aplica_no_estado!(estado, saida)
      return unless estado.is_a?(Hash)

      por_id = Array(estado['turnOrder']).select { |c| c.is_a?(Hash) }.index_by { |c| c['id'].to_s }
      Array(saida.dig('estadoNovo', 'fichas')).each do |f|
        c = por_id[f['id'].to_s]
        next unless c

        if f.key?('pv')
          c['hp'] = [f['pv'].to_i, 0].max
          c['isDead'] = true if c['type'] == 'npc' && c['hp'] <= 0
        end
        status = Array(f['status']).filter_map { |s| s.is_a?(Hash) ? s.slice('id', 'conjurador', 'concentracao', 'duracao', 'magia') : nil }
        status.any? ? c['status'] = status : c.delete('status')
        magia = f['concentracao'].is_a?(Hash) ? f['concentracao']['magia'].presence : nil
        magia ? c['concentracao'] = magia : c.delete('concentracao')
      end

      eventos = Array(saida['eventos'])
      zonas = Array(estado['zonas']).select { |z| z.is_a?(Hash) }
      fim = eventos.select { |ev| ev['tipo'] == 'concentracao' && ev['estado'] == 'fim' }.map { |ev| ev['conjurador'].to_s }
      zonas.reject! { |z| z['concentracao'] && fim.include?(z['conjurador'].to_s) }
      eventos.each do |ev|
        case ev['tipo']
        when 'zona_criada'
          zonas << ev.slice('instancia', 'zona', 'nome', 'magia', 'conjurador', 'centro', 'forma', 'raio_m', 'cd', 'circulo',
                            'duracao', 'concentracao')
        when 'zona_movida'
          z = zonas.find { |x| x['instancia'] == ev['instancia'] }
          z['centro'] = ev['para'] if z
        end
      end
      zonas.any? ? estado['zonas'] = zonas : estado.delete('zonas')
    end

    # o passo do anfitrião não traz as zonas (moram fora do CombatState do motor): as guardadas seguem, menos as de quem
    # não concentra mais no estado novo
    def com_as_zonas(estado, anterior)
      return estado if estado.key?('zonas') || !anterior.is_a?(Hash) || anterior['zonas'].blank?

      concentrando = Array(estado['turnOrder']).select { |c| c.is_a?(Hash) && c['concentracao'].present? }.map { |c| c['id'].to_s }
      sem_a_chave = Array(estado['turnOrder']).none? { |c| c.is_a?(Hash) && c.key?('concentracao') }
      zonas = Array(anterior['zonas']).select do |z|
        z.is_a?(Hash) && (!z['concentracao'] || sem_a_chave || concentrando.include?(z['conjurador'].to_s))
      end
      zonas.any? ? estado.merge('zonas' => zonas) : estado
    end

    # o retrato do anfitrião bate com o estado guardado: toda ficha é de um combatente do `turnOrder`, com os mesmos PV
    # e a mesma CA (o resto — mods, TR, CD — vem do motor dele; a Fase 2 os guarda no estado)
    def confere_retrato!(estado, entrada)
      ordem = estado.is_a?(Hash) ? Array(estado['turnOrder']).select { |c| c.is_a?(Hash) } : []
      por_id = ordem.index_by { |c| c['id'].to_s }
      fichas = [entrada['conjurador'], *Array(entrada['alvos']), *Array(entrada['cena'])].compact
      raise Recusa, 'retrato sem conjurador' unless entrada['conjurador'].is_a?(Hash)

      fichas.each do |f|
        c = por_id[f['id'].to_s]
        raise Recusa, "retrato com quem não está no encontro: #{f['id']}" unless c
        raise Recusa, "retrato com PV diferente do estado (#{f['id']})" if c.key?('hp') && c['hp'].to_i != f['pv'].to_i
        raise Recusa, "retrato com CA diferente do estado (#{f['id']})" if c.key?('ac') && c['ac'].to_i != f['ca'].to_i
      end
    end

    # o anfitrião calado por `FALHA_S`: o participante que pediu assume (o estado e a conta dos dados seguem)
    def assume!(servidor, conta, id, agora: Time.current)
      trava(servidor, id) do
        e = le!(servidor, id)
        raise Recusa.new('fora do encontro', :forbidden) unless e['participantes'].include?(conta.id)
        return e if e['anfitriao'] == conta.id
        raise Recusa.new('o anfitrião está vivo', :conflict) if agora.to_f - e['vivo_em'].to_f < FALHA_S

        e.merge!('anfitriao' => conta.id, 'v' => e['v'] + 1, 'vivo_em' => agora.to_f)
        grava!(e)
        publica!(e, 'assume', conta)
        e
      end
    end

    # fecha; devolve as mortas conferidas (as hostis com hp ≤ 0 ou isDead no último estado guardado)
    # (doc 54 §11 B3) e cabem no teto: o maior PV visto das mortas, somado, até o dano possível no tempo desde a abertura
    def fim!(servidor, conta, id, como:, mortas: [], agora: Time.current)
      trava(servidor, id) do
        e = le!(servidor, id)
        raise Recusa.new('só o anfitrião fecha', :forbidden) unless e['anfitriao'] == conta.id

        vistas = mortas_do_estado(e['estado'])
        conferidas = no_teto(e, Array(mortas).map(&:to_s).uniq & vistas, agora)
        Eventos::Armazem.set(chave(servidor.id, id), nil.to_json, ex: 1)
        indice!(servidor.id) { |ids| ids - [e['id']] }
        publica!(e, 'fim', conta, como: como.to_s, mortas: conferidas)
        { encontro: e, mortas: conferidas, recusadas: Array(mortas).map(&:to_s) - conferidas }
      end
    end

    # (doc 54 §11 B3) o maior PV que cada npc já teve no encontro (o npc pode entrar depois da abertura)
    def anota_o_hp!(e, estado)
      visto = e['hp_visto'].is_a?(Hash) ? e['hp_visto'] : {}
      Array(estado['turnOrder']).each do |c|
        next unless c.is_a?(Hash) && c['type'] == 'npc'

        visto[c['id'].to_s] = [visto[c['id'].to_s].to_i, c['hp'].to_i, c['maxHp'].to_i].max
      end
      e['hp_visto'] = visto
    end

    # as mortas, em ordem, enquanto o PV delas somado cabe no dano possível; o excesso fica de fora (vira recusada)
    def no_teto(e, mortas, agora)
      aberto = e['aberto_em'] || e['vivo_em']
      teto = Sobreviventes::TetoDaLuta.dano_possivel(Sobreviventes::TetoDaLuta.rodadas_possiveis(aberto, agora))
      visto = e['hp_visto'].is_a?(Hash) ? e['hp_visto'] : {}
      soma = 0
      mortas.select { |id| (soma += visto[id].to_i) <= teto }
    end

    def mortas_do_estado(estado)
      ordem = estado.is_a?(Hash) ? Array(estado['turnOrder']) : []
      ordem.select { |c| c.is_a?(Hash) && c['type'] == 'npc' && (c['isDead'] || c['hp'].to_i <= 0) }.map { |c| c['id'].to_s }
    end

    # o estado do snapshot: os encontros abertos do servidor (o novo e o que pulou uma versão relêem por aqui)
    def do_servidor(servidor_id, mapa = 'mundo')
      ids(servidor_id).filter_map do |id|
        bruto = Eventos::Armazem.get(chave(servidor_id, id))
        e = bruto && JSON.parse(bruto)
        e.is_a?(Hash) && (e['mapa'] || 'mundo') == (mapa || 'mundo') ? para_api(e) : nil
      end
    end

    def para_api(e)
      e.slice('id', 'battle_map_id', 'mapa', 'anfitriao', 'participantes', 'semente', 'v', 'dados', 'estado', 'caca')
    end

    def publica!(e, acao, conta, extra = {})
      Eventos.publica(e['servidor_id'], 'combate', { acao: acao, encontro: para_api(e) }.merge(extra), conta: conta,
                                                                                         mapa: e['mapa'] || 'mundo')
    end

    def confere_estado!(estado)
      raise Recusa, 'estado do combate ausente' unless estado.is_a?(Hash)
      raise Recusa, 'estado do combate grande demais' if estado.to_json.bytesize > BYTES_DO_ESTADO
    end

    def grava!(e)
      Eventos::Armazem.set(chave(e['servidor_id'], e['id']), e.to_json, ex: VALIDADE_S)
    end

    # (M-05) um de cada vez no mesmo encontro; a trava que não veio em 3 s é o 409 (o cliente tenta de novo)
    def trava(servidor, id, &)
      Eventos::Armazem.com_trava(chave(servidor.id, id), espera: ESPERA_DA_TRAVA_S, &)
    rescue Eventos::Armazem::Ocupado
      raise Recusa.new('o encontro está ocupado: tente de novo', :conflict)
    end

    def chave(servidor_id, id)
      "servidor_encontros/#{servidor_id}/#{id}"
    end

    def ids(servidor_id)
      bruto = Eventos::Armazem.get("servidor_encontros/#{servidor_id}/abertos")
      lista = bruto && JSON.parse(bruto)
      lista.is_a?(Array) ? lista : []
    end

    def indice!(servidor_id)
      Eventos::Armazem.com_trava("servidor_encontros/#{servidor_id}/abertos") do
        Eventos::Armazem.set("servidor_encontros/#{servidor_id}/abertos", yield(ids(servidor_id)).to_json, ex: VALIDADE_DO_INDICE_S)
      end
    end
  end
end
