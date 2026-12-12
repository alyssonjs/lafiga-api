# frozen_string_literal: true

module Sobreviventes
  # O COMPANHEIRO (R8, dia 10; `roteiro-dos-dias.md` §14): o andarilho que chegou à vila como `companheiro` (`Servidores::
  # Andarilhos`). Duas ordens pela conversa, e o servidor é a fonte da verdade (quem ele segue, os PV, a luta):
  #
  # - **Seguir**: anda atrás do jogador (o servidor guarda `segue` e a célula do dono; o cliente desenha o companheiro pela rota
  #   de NPC, `npcs.ts`), LUTA contra o lobo que está a ≤ 2 células do dono (o bloco simples: ataque +4 contra a CA do lobo, dano
  #   1d8+2, uma vez por tique de 5 s), CARREGA 10 kg (a carga do dono sobe `CARGA_G`; `bonus_g`) e VOLTA para a vila quando chega
  #   a 20% dos PV (`volta`, sem morrer: os PV nunca passam de 1 para baixo) ou quando o dono sai (offline, caído, outro mapa).
  # - **Ficar**: volta à ronda (o estado `ronda`, em que o guarda e ele guarnecem a vila).
  # - **UM por vez para o grupo**: `segue` guarda o id do sobrevivente; outro jogador pedindo "Seguir" leva a recusa com o NOME de
  #   quem já o tem (a menos que o dono tenha saído: aí o companheiro é solto na hora). Só o dono manda "Ficar".
  # - **A cura**: ferido, ele descansa e volta com os PV cheios na manhã seguinte (6h); `volta` não aceita "Seguir" até lá.
  #
  # Estado em `mapa.recursos['companheiro']` → { estado: ronda | segue | volta, segue: id, segue_nome:, pv:, pv_max:, col:, lin:,
  # seguiu_em:, recuou_em:, cura_em: }. O tique vem do `ProcessoRelogio#pista_rapida`, ao lado da matilha e da onda; a ordem de
  # trava é a de sempre (sobreviventes, mapa, blocos).
  module Companheiro
    module_function

    Recusa = Coleta::Recusa

    ID = 'companheiro'
    CHAVE = 'companheiro'
    PV_MAX = 18
    CA = 13
    ATAQUE = 4
    DANO = '1d8+2'
    DANO_CRITICO = '2d8+2'
    # o lobo conta como ameaça ao dono a até 2 células dele
    ALCANCE_DA_LUTA = 2
    ALCANCE_DA_MORDIDA = 1
    # a retirada: PV <= 20% do máximo
    RETIRADA_PCT = 20
    CARGA_G = 10_000
    # o jogador fala com ele dentro da vila (o mesmo raio da paliçada)
    ALCANCE_DA_CONVERSA = Palicada::RAIO_DA_VILA

    # → o estado do companheiro do mapa, ou nil sem ele (ainda não chegou à vila: os andarilhos não foram acolhidos)
    def para_api(mapa)
      reg = mapa&.recursos&.dig(CHAVE)
      return nil unless reg.is_a?(Hash)

      { estado: reg['estado'], segue: reg['segue'] && { id: reg['segue'], nome: reg['segue_nome'] },
        pv: reg['pv'], pv_max: reg['pv_max'], col: reg['col'], lin: reg['lin'],
        carga_g: reg['estado'] == 'segue' ? CARGA_G : 0, recuou_em: reg['recuou_em'], cura_em: reg['cura_em'] }
    end

    # o bônus de carga do sobrevivente em gramas: 10 kg se ELE é quem o companheiro segue; 0 senão
    def bonus_g(sobrevivente)
      mapa_id = sobrevivente.posicao.is_a?(Hash) ? sobrevivente.posicao['battle_map_id'] : nil
      return 0 unless mapa_id

      reg = BattleMap.where(id: mapa_id).pick(Arel.sql("recursos -> 'companheiro'"))
      reg.is_a?(Hash) && reg['estado'] == 'segue' && reg['segue'] == sobrevivente.id ? CARGA_G : 0
    end

    # "Seguir": o companheiro `morando` na vila passa a andar com o sobrevivente → { companheiro:, ja_estava: }
    def seguir!(mapa, sobrevivente, minuto:)
      sobrevivente.with_lock do
        raise Recusa, 'o sobrevivente não está de pé' unless Saude.de_pe?(sobrevivente)

        mapa.with_lock do
          resolve!(mapa, minuto)
          nome = presente!(mapa)
          perto_da_vila!(mapa, sobrevivente)
          reg = registro(mapa)
          dono = reg['estado'] == 'segue' ? Sobrevivente.find_by(id: reg['segue']) : nil
          dono = nil unless dono && ainda_com_ele?(dono, mapa, Time.current)
          next({ companheiro: para_api(mapa), ja_estava: true }) if dono&.id == sobrevivente.id
          raise Recusa, "#{nome} está com #{dono.nome}" if dono
          raise Recusa, "#{nome} está ferido e descansa até o amanhecer" if reg['estado'] == 'volta'

          novo = reg.merge('estado' => 'segue', 'segue' => sobrevivente.id, 'segue_nome' => sobrevivente.nome,
                           'seguiu_em' => minuto, 'col' => posicao_de(sobrevivente)['col'], 'lin' => posicao_de(sobrevivente)['lin'])
          grava!(mapa, novo)
          { companheiro: para_api(mapa), ja_estava: false }
        end
      end
    end

    # "Ficar": só quem o tem manda; ele volta à ronda → { companheiro:, ja_estava: }
    def ficar!(mapa, sobrevivente, minuto:)
      sobrevivente.with_lock do
        mapa.with_lock do
          resolve!(mapa, minuto)
          nome = presente!(mapa)
          reg = registro(mapa)
          next({ companheiro: para_api(mapa), ja_estava: true }) unless reg['estado'] == 'segue'
          raise Recusa, "#{nome} está com #{reg['segue_nome']}" unless reg['segue'] == sobrevivente.id

          grava!(mapa, solto(reg))
          { companheiro: para_api(mapa), ja_estava: false }
        end
      end
    end

    # a cura da manhã seguinte à retirada (resolvida na LEITURA, pelo minuto do mundo, com a trava do mapa)
    def resolve!(mapa, minuto)
      reg = mapa.recursos[CHAVE]
      return unless reg.is_a?(Hash) && reg['estado'] == 'volta' && minuto >= reg['cura_em'].to_i

      grava!(mapa, reg.except('cura_em').merge('estado' => 'ronda', 'pv' => reg['pv_max'], 'curado_em' => minuto))
    end

    def precisa_resolver?(mapa, minuto)
      reg = mapa.recursos[CHAVE]
      reg.is_a?(Hash) && reg['estado'] == 'volta' && minuto >= reg['cura_em'].to_i
    end

    # --- o tique de 5 s ---

    def tique!(agora:)
      ids = BattleMap.where(armazenamento: 'blocos').where('recursos @> ?::jsonb', { CHAVE => { 'estado' => 'segue' } }.to_json).pluck(:id)
      ids.sum do |id|
        tique_no_mapa!(BattleMap.find(id), agora: agora) ? 1 : 0
      rescue StandardError => e
        Rails.logger.error("[companheiro] o mapa #{id} falhou: #{e.class}: #{e.message}")
        0
      end
    end

    # → true se mexeu em algo neste tique (a luta, a retirada ou o dono que saiu)
    def tique_no_mapa!(mapa, agora:)
      vila = mapa.servidor&.vila || mapa.group&.vila
      mundo = vila&.mundo
      return false unless mundo

      minuto = mundo.minuto_em(agora)
      BattleMap.transaction do
        vila.sobreviventes.order(:id).lock.load
        mapa.lock!
        reg = mapa.recursos[CHAVE]
        return false unless reg.is_a?(Hash) && reg['estado'] == 'segue'

        dono = vila.sobreviventes.find_by(id: reg['segue'])
        unless dono && ainda_com_ele?(dono, mapa, agora)
          grava!(mapa, solto(reg).merge('col' => reg['col'], 'lin' => reg['lin']))
          return true
        end

        ponto = posicao_de(dono)
        reg = reg.merge('col' => ponto['col'], 'lin' => ponto['lin'])
        reg, lutou = luta!(mapa, reg, dono, mundo, minuto, agora)
        reg = recua(reg, minuto) if reg['pv'].to_i * 100 <= reg['pv_max'].to_i * RETIRADA_PCT
        mudou = reg != mapa.recursos[CHAVE]
        grava!(mapa, reg) if mudou
        mudou || lutou
      end
    end

    # o bloco de luta: o companheiro ataca o lobo vivo mais perto do dono (a ≤ 2) e os lobos colados nele (a ≤ 1) mordem o
    # companheiro, um por tique → [registro novo, lutou?]
    def luta!(mapa, reg, dono, mundo, minuto, agora)
      ponto = posicao_de(dono)
      blocos = Matilha.blocos_perto(mapa, ponto['col'], ponto['lin'], ALCANCE_DA_LUTA + 2)
      lobos = blocos.flat_map { |b| b.objetos.select { |o| lobo_vivo?(o) }.map { |o| [b, o] } }
      perto = lobos.select { |_, o| Caca.distancia(o['col'], o['lin'], ponto['col'], ponto['lin']) <= ALCANCE_DA_LUTA }
                   .sort_by { |_, o| [Caca.distancia(o['col'], o['lin'], ponto['col'], ponto['lin']), o['id'].to_s] }
      return [reg, false] if perto.empty?

      janela = (agora.to_f / 5).floor
      bloco, lobo = perto.first
      ataca!(mapa, bloco, lobo, dono, mundo, minuto, janela)
      mordedor = perto.map { |b, o| [b, mapa_do(b, o)] }.find { |_, o| o && o['estado'] == 'vivo' && Caca.distancia(o['col'], o['lin'], ponto['col'], ponto['lin']) <= ALCANCE_DA_MORDIDA }
      return [reg, true] unless mordedor

      [reg.merge('pv' => morde!(reg, mordedor.last, dono, mapa, mundo, minuto, janela)), true]
    end

    # o ataque do companheiro: +ATAQUE contra a CA do lobo, DANO (2 dados no crítico); grava o lobo
    def ataca!(mapa, bloco, lobo, dono, mundo, minuto, janela)
      chave = "companheiro:#{mapa.id}:#{lobo['id']}:t-#{janela}"
      return if Dados::Rolagem.exists?(chave: chave)

      regra = Caca.especie('lobo')
      contexto = contexto_de(mundo, dono, mapa, lobo, minuto)
      teste = Dados::Teste.call(chave: chave, situacional: ATAQUE, cd: regra['ca'], fonte: :hmac, contexto: contexto)
      natural = teste.detalhe.fetch('natural')
      acertou = natural == 20 || (natural != 1 && teste.total >= regra['ca'])
      return unless acertou

      dano = Dados::Rola.call(expressao: natural == 20 ? DANO_CRITICO : DANO, chave: "#{chave}:dano", fonte: :hmac, contexto: contexto).total
      novo = lobo.merge('pv' => [lobo['pv'].to_i - dano, 0].max)
      novo = novo.merge('estado' => 'abatido', 'abatido_por' => ID) if novo['pv'].zero?
      CacaNoMundo.grava!(bloco, CacaNoMundo.troca(bloco.objetos, novo), nil)
    end

    # a mordida do lobo no companheiro → os PV novos (nunca abaixo de 1: ninguém morre de vez no roteiro)
    def morde!(reg, lobo, dono, mapa, mundo, minuto, janela)
      chave = "companheiro-mordido:#{mapa.id}:#{lobo['id']}:t-#{janela}"
      return reg['pv'] if Dados::Rolagem.exists?(chave: chave)

      mordida = Matilha::REGRA.fetch('mordida')
      contexto = contexto_de(mundo, dono, mapa, lobo, minuto).merge('causa' => 'companheiro_mordido')
      teste = Dados::Teste.call(chave: chave, situacional: mordida.fetch('ataque'), cd: CA, fonte: :hmac, contexto: contexto)
      natural = teste.detalhe.fetch('natural')
      return reg['pv'] unless natural == 20 || (natural != 1 && teste.total >= CA)

      dano = Dados::Rola.call(expressao: natural == 20 ? '4d4+2' : mordida.fetch('dano'), chave: "#{chave}:dano", fonte: :hmac, contexto: contexto).total
      [reg['pv'].to_i - dano, 1].max
    end

    # --- internos ---

    def lobo_vivo?(objeto)
      objeto['tipo'] == MapaBloco::BICHO && objeto['especie'] == 'lobo' && objeto['estado'] == 'vivo'
    end

    # o lobo do bloco de onde veio o par, relido (o ataque pode tê-lo abatido)
    def mapa_do(bloco, lobo)
      bloco.objetos.find { |o| o['id'] == lobo['id'] }
    end

    def contexto_de(mundo, dono, mapa, lobo, minuto)
      { 'mundo_id' => mundo.id, 'sobrevivente_id' => dono.id, 'mapa_id' => mapa.id, 'objeto_id' => lobo['id'],
        'causa' => 'companheiro', 'minuto' => minuto }
    end

    # o registro do mapa; sem ele, o do companheiro que acabou de chegar (ronda, PV cheios)
    def registro(mapa)
      mapa.recursos[CHAVE].is_a?(Hash) ? mapa.recursos[CHAVE] : { 'estado' => 'ronda', 'pv' => PV_MAX, 'pv_max' => PV_MAX }
    end

    def grava!(mapa, reg)
      mapa.update!(recursos: mapa.recursos.merge(CHAVE => reg))
    end

    def solto(reg)
      reg.except('segue', 'segue_nome').merge('estado' => 'ronda')
    end

    # a retirada: volta para a vila e descansa até o amanhecer seguinte
    def recua(reg, minuto)
      reg.except('segue', 'segue_nome').merge('estado' => 'volta', 'recuou_em' => minuto,
                                              'cura_em' => Servidores::Moradores.manha_apos(minuto))
    end

    # o morador `companheiro` está na vila (morando) → o nome dele; senão a recusa (ainda não chegou)
    def presente!(mapa)
      m = mapa.recursos.dig('vila_da_coluna', 'moradores')&.find { |x| x['id'] == ID }
      raise Servidores::Moradores::NaoEncontrado, 'Not found' unless m
      raise Recusa, "#{m['nome']} ainda não chegou à vila" unless m['estado'] == 'morando'

      m['nome']
    end

    def perto_da_vila!(mapa, sobrevivente)
      p = posicao_de(sobrevivente)
      dentro = p['battle_map_id'].to_i == mapa.id && p['col'] && p['lin'] &&
               Palicada.na_vila?(mapa, p['col'].to_i, p['lin'].to_i, raio: ALCANCE_DA_CONVERSA)
      raise Recusa, 'longe demais do companheiro' unless dentro
    end

    def posicao_de(sobrevivente)
      sobrevivente.posicao.is_a?(Hash) ? sobrevivente.posicao : {}
    end

    # o dono ainda está com ele? online, de pé e neste mapa
    def ainda_com_ele?(dono, mapa, agora)
      Saude.de_pe?(dono) && posicao_de(dono)['battle_map_id'].to_i == mapa.id &&
        dono.batimento_em.present? && dono.batimento_em >= agora - Saude::JANELA_ONLINE_S.seconds
    end
  end
end
