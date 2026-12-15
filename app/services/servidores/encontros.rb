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
      attr_reader :status

      def initialize(msg, status = :unprocessable_entity)
        super(msg)
        @status = status
      end
    end

    module_function

    MAPA = /\A(mundo|area:[a-z0-9][a-z0-9-]{0,63})\z/

    def abre!(servidor, conta, battle_map_id:, estado:, mapa: 'mundo', agora: Time.current)
      confere_estado!(estado)
      mapa = mapa.presence || 'mundo'
      raise Recusa, "mapa inválido: #{mapa}" unless MAPA.match?(mapa)

      e = { 'id' => SecureRandom.hex(6), 'servidor_id' => servidor.id, 'battle_map_id' => battle_map_id.presence&.to_i, 'mapa' => mapa,
            'anfitriao' => conta.id, 'participantes' => [conta.id], 'semente' => SecureRandom.random_number(2**31),
            'v' => 1, 'dados' => 0, 'estado' => estado, 'vivo_em' => agora.to_f }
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

    def passo!(servidor, conta, id, v:, estado:, dados:, eventos: [], agora: Time.current)
      trava(servidor, id) do
        e = le!(servidor, id)
        raise Recusa.new('só o anfitrião manda o passo', :forbidden) unless e['anfitriao'] == conta.id
        raise Recusa.new("versão #{v} fora da vez (o encontro está na #{e['v']})", :conflict) unless v.to_i == e['v']
        raise Recusa.new('os dados não voltam') if dados.to_i < e['dados']

        confere_estado!(estado)
        e.merge!('v' => e['v'] + 1, 'estado' => estado, 'dados' => dados.to_i, 'vivo_em' => agora.to_f)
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
    # roda o núcleo com a SEMENTE do encontro a partir do contador (`dados`) e avança o contador pelo que saiu. O estado
    # não muda aqui: o anfitrião aplica os eventos no motor e manda o `passo` (com `dados` ≥ o novo contador).
    def conjura!(servidor, conta, id, v:, entrada:)
      trava(servidor, id) do
        e = le!(servidor, id)
        raise Recusa.new('só o anfitrião conjura pelo servidor', :forbidden) unless e['anfitriao'] == conta.id
        raise Recusa.new("versão #{v} fora da vez (o encontro está na #{e['v']})", :conflict) unless v.to_i == e['v']
        raise Recusa, 'entrada da magia ausente' unless entrada.is_a?(Hash)
        raise Recusa, 'entrada da magia grande demais' if entrada.to_json.bytesize > BYTES_DO_ESTADO

        confere_retrato!(e['estado'], entrada)
        saida = Regras::Magias.conjura(entrada.except('dados').merge('dados' => { 'semente' => e['semente'], 'inicio' => e['dados'] }))
        recusa = Array(saida['eventos']).find { |ev| ev['tipo'] == 'recusa' }
        raise Recusa, recusa['motivo'] if recusa

        e['dados'] = e['dados'] + saida.dig('dados', 'usados').to_i
        grava!(e)
        publica!(e, 'conjura', conta, eventos: saida['eventos'])
        { encontro: e, resolucao: saida.slice('eventos', 'dados') }
      end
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
    def fim!(servidor, conta, id, como:, mortas: [])
      trava(servidor, id) do
        e = le!(servidor, id)
        raise Recusa.new('só o anfitrião fecha', :forbidden) unless e['anfitriao'] == conta.id

        vistas = mortas_do_estado(e['estado'])
        conferidas = Array(mortas).map(&:to_s) & vistas
        Eventos::Armazem.set(chave(servidor.id, id), nil.to_json, ex: 1)
        indice!(servidor.id) { |ids| ids - [e['id']] }
        publica!(e, 'fim', conta, como: como.to_s, mortas: conferidas)
        { encontro: e, mortas: conferidas, recusadas: Array(mortas).map(&:to_s) - conferidas }
      end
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
      e.slice('id', 'battle_map_id', 'mapa', 'anfitriao', 'participantes', 'semente', 'v', 'dados', 'estado')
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
