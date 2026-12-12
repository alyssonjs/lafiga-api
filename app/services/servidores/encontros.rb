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
  module Encontros
    VALIDADE_S = 3600
    FALHA_S = 15
    BYTES_DO_ESTADO = 12_000

    class Recusa < StandardError
      attr_reader :status

      def initialize(msg, status = :unprocessable_entity)
        super(msg)
        @status = status
      end
    end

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
      e = le!(servidor, id)
      return e if e['participantes'].include?(conta.id)

      e['participantes'] << conta.id
      grava!(e)
      publica!(e, 'entra', conta)
      e
    end

    def passo!(servidor, conta, id, v:, estado:, dados:, eventos: [], agora: Time.current)
      e = le!(servidor, id)
      raise Recusa.new('só o anfitrião manda o passo', :forbidden) unless e['anfitriao'] == conta.id
      raise Recusa.new("versão #{v} fora da vez (o encontro está na #{e['v']})", :conflict) unless v.to_i == e['v']
      raise Recusa.new('os dados não voltam') if dados.to_i < e['dados']

      confere_estado!(estado)
      e.merge!('v' => e['v'] + 1, 'estado' => estado, 'dados' => dados.to_i, 'vivo_em' => agora.to_f)
      anota_o_hp!(e, estado)
      grava!(e)
      publica!(e, 'passo', conta, eventos: Array(eventos).last(8))
      e
    end

    def intencao!(servidor, conta, id, intencao)
      e = le!(servidor, id)
      raise Recusa.new('fora do encontro', :forbidden) unless e['participantes'].include?(conta.id)

      Eventos.publica(servidor, 'combate_intencao', { encontro_id: e['id'], de: conta.id, intencao: intencao }, conta: conta,
                                                                                                         mapa: e['mapa'] || 'mundo')
      e
    end

    def pulso!(servidor, conta, id, agora: Time.current)
      e = le!(servidor, id)
      raise Recusa.new('só o anfitrião', :forbidden) unless e['anfitriao'] == conta.id

      e['vivo_em'] = agora.to_f
      grava!(e)
      e
    end

    # o anfitrião calado por `FALHA_S`: o participante que pediu assume (o estado e a conta dos dados seguem)
    def assume!(servidor, conta, id, agora: Time.current)
      e = le!(servidor, id)
      raise Recusa.new('fora do encontro', :forbidden) unless e['participantes'].include?(conta.id)
      return e if e['anfitriao'] == conta.id
      raise Recusa.new('o anfitrião está vivo', :conflict) if agora.to_f - e['vivo_em'].to_f < FALHA_S

      e.merge!('anfitriao' => conta.id, 'v' => e['v'] + 1, 'vivo_em' => agora.to_f)
      grava!(e)
      publica!(e, 'assume', conta)
      e
    end

    # fecha; devolve as mortas conferidas (as hostis com hp ≤ 0 ou isDead no último estado guardado)
    # (doc 54 §11 B3) e cabem no teto: o maior PV visto das mortas, somado, até o dano possível no tempo desde a abertura
    def fim!(servidor, conta, id, como:, mortas: [], agora: Time.current)
      e = le!(servidor, id)
      raise Recusa.new('só o anfitrião fecha', :forbidden) unless e['anfitriao'] == conta.id

      vistas = mortas_do_estado(e['estado'])
      conferidas = no_teto(e, Array(mortas).map(&:to_s).uniq & vistas, agora)
      Eventos::Armazem.set(chave(servidor.id, id), nil.to_json, ex: 1)
      indice!(servidor.id) { |ids| ids - [e['id']] }
      publica!(e, 'fim', conta, como: como.to_s, mortas: conferidas)
      { encontro: e, mortas: conferidas, recusadas: Array(mortas).map(&:to_s) - conferidas }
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

    def chave(servidor_id, id)
      "servidor_encontros/#{servidor_id}/#{id}"
    end

    def ids(servidor_id)
      bruto = Eventos::Armazem.get("servidor_encontros/#{servidor_id}/abertos")
      lista = bruto && JSON.parse(bruto)
      lista.is_a?(Array) ? lista : []
    end

    def indice!(servidor_id)
      Eventos::Armazem.set("servidor_encontros/#{servidor_id}/abertos", yield(ids(servidor_id)).to_json, ex: VALIDADE_S)
    end
  end
end
