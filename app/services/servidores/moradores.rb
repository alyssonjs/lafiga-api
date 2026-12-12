# frozen_string_literal: true

module Servidores
  # OS MORADORES DA VILA DA COLUNA (R3, DD-188; `roteiro-dos-dias.md` §2 e §3): o construtor, a ferreira e o coureiro que
  # estão trancados nas três casas. O estado mora no mapa do servidor, em `recursos['vila_da_coluna']['moradores']` (o
  # semeio é do `Servidores::Recursos`; aqui só o estado muda), sempre com a trava do mapa. Sem tabela: são três por mapa.
  #
  # As transições (a regra do roteiro: "o artesão não morre de vez"):
  #   trancado ──abre!──▶ morando ──cai!──▶ caido ──socorre!──▶ morando
  #                          │  ▲               │ (a manhã sem socorro)
  #                          ▼  │ (R7)          ▼
  #                      trabalhando        fugido ──(o dia seguinte, vila segura)──▶ morando
  # - `abre!`: o jogador a até ALCANCE_DA_PORTA células da porta e nenhum lobo vivo (e que não esteja fugindo) a até
  #   RAIO_DOS_LOBOS do centro da vila; idempotente. O morador `morando` ocupa a cama da casa dele (`cama` = o índice da casa).
  # - `cai!`: quem põe o morador no chão é a defesa (R5, sem rota aqui); vale de `morando` e de `trabalhando`.
  # - `socorre!`: um jogador perto do morador caído, antes da manhã (as 6h do relógio do mundo seguinte ao `caido_em`).
  # - a manhã sem socorro e a volta do fugido são resolvidas na LEITURA (`resolve!`), pelo minuto do mundo, sem agenda: o
  #   caído vira `fugido` na manhã e o fugido volta `morando` na manhã seguinte, se a vila estiver segura (sem lobo).
  # - `trabalhando` é só um estado válido: quem o liga e desliga é o R7 (as oficinas e o lote diário).
  #
  # R8 (a Lia, o guarda e o companheiro; `roteiro-dos-dias.md` §14): três estados a mais, para quem NÃO está trancado na vila.
  #   escondida ──alimenta!──▶ a_caminho ──(a manhã seguinte)──▶ morando      (a Lia, no celeiro do moinho velho)
  #   (`Andarilhos`) ──acolhe!──▶ a_caminho ──(90 min de jogo)──▶ morando      (o guarda e o companheiro, ids `guarda`/`companheiro`)
  # - `alimenta!`: a Lia pede 2 porções de comida (qualquer item com comida, tiradas do inventário pelo servidor); saciada, vira
  #   `a_caminho` e chega sozinha (regra do roteiro: nada de escolta) na manhã seguinte: `morando`, com a cama na casa que tem vaga.
  #   Sem vaga em nenhuma casa (3 lugares por casa), ela mora sem cama (`cama: nil`) e dorme ao relento, junto da fogueira.
  # - `escondida` e `a_caminho` não aparecem na vila: o cliente só desenha a Lia escondida na porta do celeiro (`local`).
  module Moradores
    module_function

    Recusa = Sobreviventes::Coleta::Recusa
    class NaoEncontrado < StandardError; end

    ESTADOS = %w[trancado morando trabalhando caido fugido escondida a_caminho].freeze
    # a Lia pede 2 porções; quem chega pelos andarilhos leva 90 min de jogo até a vila
    PORCOES_DA_LIA = 2
    CAMINHO_DOS_ANDARILHOS_MIN = 90
    # os lugares de cama de uma casa da vila da coluna (`Termica::PECAS['casa']['lugares']`)
    LUGARES_POR_CASA = 3
    ALCANCE_DA_PORTA = 3
    RAIO_DOS_LOBOS = 12
    # a manhã do relógio do mundo: o dia começa às 6h (`Mundo::Relogio::PERIODOS`)
    MANHA_MIN = 360

    # os moradores do mapa, já com a manhã resolvida → [{ id, nome, oficio, estado, casa:, cama:, … }]
    def lista(mapa, minuto:)
      return [] unless mapa.recursos['vila_da_coluna'].is_a?(Hash)

      mapa.with_lock { resolve!(mapa, minuto) } if precisa_resolver?(mapa, minuto)
      vila = mapa.recursos['vila_da_coluna']
      lugar = MoinhoVelho.lugar(mapa)
      (vila['moradores'] || []).map { |m| para_api(vila, m, lugar: lugar) }
    end

    # abre a porta do morador `trancado` → { morador:, ja_estava: }
    def abre!(mapa, sobrevivente, npc, minuto:)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        mapa.with_lock do
          resolve!(mapa, minuto)
          vila, i = acha!(mapa, npc)
          m = vila['moradores'][i]
          next({ morador: para_api(vila, m), ja_estava: true }) unless m['estado'] == 'trancado'

          perto!(sobrevivente, mapa, porta_de(vila, m), 'longe demais da porta')
          raise Recusa, 'os lobos ainda rondam a casa' if lobos_na_vila(mapa, vila).any?

          novo = m.merge('estado' => 'morando', 'cama' => m['casa'], 'libertado_em' => minuto)
          { morador: para_api(vila, grava!(mapa, vila, i, novo)), ja_estava: false }
        end
      end
    end

    # o socorro ao morador `caido` antes da manhã → { morador:, ja_estava: }
    def socorre!(mapa, sobrevivente, npc, minuto:)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        mapa.with_lock do
          resolve!(mapa, minuto)
          vila, i = acha!(mapa, npc)
          m = vila['moradores'][i]
          next({ morador: para_api(vila, m), ja_estava: true }) if %w[morando trabalhando].include?(m['estado'])
          raise Recusa, "#{m['nome']} fugiu para o mato" if m['estado'] == 'fugido'
          raise Recusa, "#{m['nome']} não está caído" unless m['estado'] == 'caido'

          perto!(sobrevivente, mapa, onde_esta(vila, m), 'longe demais do morador')
          novo = m.except('caido_em').merge('estado' => 'morando', 'cama' => m['casa'], 'socorrido_em' => minuto)
          { morador: para_api(vila, grava!(mapa, vila, i, novo)), ja_estava: false }
        end
      end
    end

    # A Lia `escondida` pede comida (R8, dia 7): `PORCOES_DA_LIA` porções tiradas do inventário pelo servidor (como as provas da
    # Vau tiram itens); `item` (api_index) escolhe o que dar, sem ele o servidor junta as unidades de comida de menos comida_g
    # até fechar as porções. Saciada, vira `a_caminho` e chega na manhã seguinte (`resolve!`).
    # → { morador:, ja_estava:, porcoes:, itens: { api_index => n } }
    def alimenta!(mapa, sobrevivente, npc, minuto:, item: nil)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        mapa.with_lock do
          resolve!(mapa, minuto)
          vila, i = acha!(mapa, npc)
          m = vila['moradores'][i]
          next({ morador: para_api(vila, m), ja_estava: true, porcoes: 0, itens: {} }) if %w[a_caminho morando trabalhando].include?(m['estado'])
          raise Recusa, "#{m['nome']} não precisa de comida" unless m['estado'] == 'escondida'

          perto!(sobrevivente, mapa, porta_do_lugar(mapa, m), 'longe demais do celeiro')
          itens = porcoes_de_comida!(sobrevivente, item)
          Sobreviventes::Inventario.tira!(sobrevivente, itens)
          novo = m.merge('estado' => 'a_caminho', 'alimentada_em' => minuto, 'chega_em' => manha_apos(minuto))
          { morador: para_api(vila, grava!(mapa, vila, i, novo)), ja_estava: false, porcoes: PORCOES_DA_LIA, itens: itens }
        end
      end
    end

    # o morador cai (a defesa, R5): `morando` ou `trabalhando` → `caido`; onde = a célula, se não for a da porta
    def cai!(mapa, npc, minuto:, onde: nil)
      mapa.with_lock do
        vila, i = acha!(mapa, npc)
        m = vila['moradores'][i]
        raise Recusa, "#{m['nome']} não pode cair agora" unless %w[morando trabalhando].include?(m['estado'])

        novo = m.merge('estado' => 'caido', 'caido_em' => minuto)
        novo['onde'] = { 'col' => onde[:col], 'lin' => onde[:lin] } if onde
        para_api(vila, grava!(mapa, vila, i, novo))
      end
    end

    # a primeira manhã (6h) depois de `minuto`
    def manha_apos(minuto)
      dia, resto = minuto.divmod(Mundo::Relogio::MINUTOS_NO_DIA)
      ((resto < MANHA_MIN ? dia : dia + 1) * Mundo::Relogio::MINUTOS_NO_DIA) + MANHA_MIN
    end

    # o lobo que ameaça a vila: vivo, a até RAIO_DOS_LOBOS do centro e não fugindo (com os PV na faixa da fuga o lobo volta à toca)
    def lobos_na_vila(mapa, vila)
      pares = Recursos.blocos_do_raio(mapa, vila['col'], vila['lin'], RAIO_DOS_LOBOS)
      mapa.mapa_blocos.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq).flat_map(&:objetos).select do |o|
        o['tipo'] == MapaBloco::BICHO && o['especie'] == 'lobo' && o['estado'] == 'vivo' && !fugindo?(o) &&
          Sobreviventes::Caca.distancia(o['col'], o['lin'], vila['col'], vila['lin']) <= RAIO_DOS_LOBOS
      end
    end

    def fugindo?(lobo)
      regra = Sobreviventes::Matilha::REGRA
      lobo['pv'].to_i * 100 <= (lobo['pv_max'] || regra.fetch('pv')) * regra.fetch('fuga_pv_pct')
    end

    # `casa` é nil para quem não mora numa casa da vila (a Lia escondida, o guarda e o companheiro); `local` é o celeiro da Lia
    # escondida (sem ele, nil); `chega_em` o minuto da chegada de quem está `a_caminho`
    def para_api(vila, m, lugar: nil)
      casa = m['casa'].nil? ? nil : vila.fetch('casas', [])[m['casa'].to_i]
      { id: m['id'], nome: m['nome'], oficio: m['oficio'], estado: m['estado'],
        casa: casa && { indice: m['casa'], col: casa['col'], lin: casa['lin'], asset: casa['asset'], porta: casa['porta'] },
        cama: m['cama'], caido_em: m['caido_em'],
        ate_a_manha: m['caido_em'] ? manha_apos(m['caido_em']) : nil,
        volta_em: m['volta_em'], onde: m['onde'], peles: m['peles'].to_i,
        chega_em: m['chega_em'], local: m['estado'] == 'escondida' ? lugar : nil }
    end

    # --- internos ---

    def precisa_resolver?(mapa, minuto)
      mapa.recursos['vila_da_coluna'].fetch('moradores', []).any? do |m|
        (m['estado'] == 'caido' && minuto >= manha_apos(m['caido_em'].to_i)) ||
          (m['estado'] == 'fugido' && minuto >= m['volta_em'].to_i) ||
          (m['estado'] == 'a_caminho' && minuto >= m['chega_em'].to_i)
      end
    end

    # a manhã sem socorro (caído → fugido) e a volta (fugido → morando, vila segura); dentro da trava do mapa
    def resolve!(mapa, minuto)
      vila = mapa.recursos['vila_da_coluna']
      return unless vila.is_a?(Hash)

      moradores = vila.fetch('moradores', []).map do |m|
        m = chega_a_vila(vila, m, minuto) if m['estado'] == 'a_caminho' && minuto >= m['chega_em'].to_i
        if m['estado'] == 'caido' && minuto >= (manha = manha_apos(m['caido_em'].to_i))
          m = m.except('caido_em', 'onde').merge('estado' => 'fugido', 'fugiu_em' => manha,
                                                'volta_em' => manha + Mundo::Relogio::MINUTOS_NO_DIA)
        end
        if m['estado'] == 'fugido' && minuto >= m['volta_em'].to_i && lobos_na_vila(mapa, vila).empty?
          m = m.except('volta_em', 'fugiu_em').merge('estado' => 'morando', 'cama' => m['casa'], 'voltou_em' => minuto)
        end
        m
      end
      return if moradores == vila['moradores']

      mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => vila.merge('moradores' => moradores)))
    end

    # quem estava `a_caminho` chega: a Lia ganha a cama da casa com vaga (a de menos moradores; a de índice menor desempata); o
    # guarda e o companheiro (`casa` nil por natureza) chegam sem cama. Sem vaga, `cama` fica nil. Não pede a vila segura: a
    # regra do roteiro é "vejo vocês lá", e chegar sozinho é o que a torna sem escolta.
    def chega_a_vila(vila, m, minuto)
      novo = m.except('chega_em', 'local').merge('estado' => 'morando', 'chegou_em' => minuto)
      return novo if m['id'] != MoinhoVelho::LIA['id']

      casa = casa_com_vaga(vila)
      novo.merge('casa' => casa, 'cama' => casa)
    end

    def casa_com_vaga(vila)
      ocupacao = vila.fetch('moradores', []).each_with_object(Hash.new(0)) do |x, h|
        h[x['cama']] += 1 if x['cama'] && %w[morando trabalhando caido].include?(x['estado'])
      end
      vila.fetch('casas', []).each_index.select { |c| ocupacao[c] < LUGARES_POR_CASA }.min_by { |c| [ocupacao[c], c] }
    end

    # a porta do celeiro onde o morador `escondida` está
    def porta_do_lugar(mapa, _morador)
      lugar = MoinhoVelho.lugar(mapa)
      raise Recusa, 'o celeiro ainda não existe' unless lugar

      lugar.fetch('porta')
    end

    # `PORCOES_DA_LIA` unidades de comida do inventário → { api_index => n }; recusa se faltam
    def porcoes_de_comida!(sobrevivente, item)
      quantidades = Sobreviventes::Inventario.quantidades(sobrevivente)
      comida = ::Item.where(api_index: quantidades.keys).pluck(:api_index, :props).to_h do |api, props|
        [api, Sobreviventes::Necessidades.comida_do_item_g(api_index: api, props: props)]
      end.select { |_, g| g.positive? }
      if item.present?
        raise Recusa, 'isso não é comida' unless comida.key?(item.to_s)
        raise Recusa, "ela pede #{PORCOES_DA_LIA} porções de comida" if quantidades[item.to_s].to_i < PORCOES_DA_LIA

        return { item.to_s => PORCOES_DA_LIA }
      end
      falta = PORCOES_DA_LIA
      dados = {}
      comida.sort_by { |api, g| [g, api] }.each do |api, _|
        usa = [quantidades[api].to_i, falta].min
        next if usa.zero?

        dados[api] = usa
        falta -= usa
        break if falta.zero?
      end
      raise Recusa, "ela pede #{PORCOES_DA_LIA} porções de comida" if falta.positive?

      dados
    end

    def acha!(mapa, npc)
      vila = mapa.recursos['vila_da_coluna']
      i = vila.is_a?(Hash) ? vila.fetch('moradores', []).index { |m| m['id'] == npc.to_s } : nil
      raise NaoEncontrado, 'Not found' unless i

      [vila, i]
    end

    def grava!(mapa, vila, indice, novo)
      moradores = vila['moradores'].dup
      moradores[indice] = novo
      mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => vila.merge('moradores' => moradores)))
      novo
    end

    def porta_de(vila, morador)
      vila.fetch('casas').fetch(morador['casa'].to_i).fetch('porta')
    end

    # o caído fica onde caiu (`onde`) ou na porta da casa dele
    def onde_esta(vila, morador)
      morador['onde'] || porta_de(vila, morador)
    end

    # o jogador (a posição que o servidor conhece) está neste mapa e a até ALCANCE_DA_PORTA células do ponto
    def perto!(sobrevivente, mapa, ponto, motivo)
      p = sobrevivente.posicao
      dentro = p.is_a?(Hash) && p['battle_map_id'].to_i == mapa.id && p['col'] && p['lin'] &&
               Sobreviventes::Caca.distancia(p['col'].to_i, p['lin'].to_i, ponto['col'], ponto['lin']) <= ALCANCE_DA_PORTA
      raise Recusa, motivo unless dentro
    end

    def de_pe!(sobrevivente)
      raise Recusa, 'o sobrevivente não está de pé' unless Sobreviventes::Saude.de_pe?(sobrevivente)
    end
  end
end
