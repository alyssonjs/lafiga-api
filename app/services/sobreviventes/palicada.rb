# frozen_string_literal: true

module Sobreviventes
  # A PALIÇADA DO JOGADOR e a BRECHA (R4, DD-188; `roteiro-dos-dias.md` §9): o trecho e o portão são peças de 1 célula
  # (`trecho_de_palicada`, `portao_da_palicada`); este serviço é PURO sobre a lista de peças: diz se elas fecham o anel em
  # volta de um centro e, se não, por onde se escapa. Quem lê o resultado é o `GET …/vila` (`palicada`) e, no R5, a onda
  # (só abre com `fechado`).
  #
  # A conta (`anel`): a busca em largura parte da célula do centro, anda nas 4 vizinhas (sem diagonal: duas peças
  # encostadas só pelo canto fecham) e não cruza a célula de um trecho ou de um portão. O portão conta como FECHADO aqui,
  # aberto ou não: o anel diz se a paliçada está montada, e o portão aberto é uma passagem de propósito (a onda lê
  # `portoes` para saber quais estão abertos). Se a busca chega a uma célula do contorno do quadrado de raio `raio`
  # (distância de Chebyshev ao centro), o anel não fecha: cada célula do contorno alcançada é uma `brecha` (por onde a
  # matilha sai ou entra; a busca para ao tocar o contorno, então os 4 cantos do quadrado nunca
  # aparecem). Uma abertura de UMA célula é brecha como qualquer outra: o roteiro quer o anel sem frestas.
  #
  # O que a conta NÃO vê: a árvore, a pedra e a água do mapa não fecham o anel (só as peças contam; é a regra mais
  # dura para o jogador e a mais simples de explicar). O raio é limitado a RAIO_MAXIMO.
  module Palicada
    module_function

    TRECHO = 'trecho_de_palicada'
    PORTAO = 'portao_da_palicada'
    TOCHA = 'tocha_de_poste'
    # a paliçada REFORÇADA do Tomé (R7, dia 10): um trecho de 1 célula que aguenta mais uma derrota (`resiste`); fecha o anel
    # como o trecho e o portão
    REFORCADA = 'palicada_reforcada'
    BARREIRAS = [TRECHO, REFORCADA, PORTAO].freeze
    RAIO_MAXIMO = 30
    # o raio em volta da vila da coluna: cobre as 3 casas (de -10 a +11 colunas, de -12 a +2 linhas do centro) com folga
    RAIO_DA_VILA = 20
    VIZINHAS = [[1, 0], [-1, 0], [0, 1], [0, -1]].freeze

    def barreira?(objeto)
      objeto['tipo'] == MapaBloco::PECA && BARREIRAS.include?(objeto['peca'])
    end

    # → { fechado:, portoes: [{ col:, lin:, aberto: }], brechas: [{ col:, lin: }] } (as brechas em ordem de linha e coluna)
    def anel(pecas, centro:, raio:)
      cx = centro[:col] || centro['col']
      cy = centro[:lin] || centro['lin']
      raio = raio.to_i.clamp(1, RAIO_MAXIMO)
      barreiras = pecas.select { |o| barreira?(o) }
      muros = barreiras.to_h { |o| [[o['col'], o['lin']], true] }
      portoes = barreiras.select { |o| o['peca'] == PORTAO }
                         .map { |o| { col: o['col'], lin: o['lin'], aberto: o['aberto'] == true } }
                         .sort_by { |p| [p[:lin], p[:col]] }

      visto = { [cx, cy] => true }
      fila = [[cx, cy]]
      brechas = []
      until fila.empty?
        c, l = fila.shift
        brechas << { col: c, lin: l } if [(c - cx).abs, (l - cy).abs].max == raio
        next if [(c - cx).abs, (l - cy).abs].max >= raio

        VIZINHAS.each do |dc, dl|
          prox = [c + dc, l + dl]
          next if visto[prox] || muros[prox]

          visto[prox] = true
          fila << prox
        end
      end
      { fechado: brechas.empty?, portoes: portoes, brechas: brechas.sort_by { |b| [b[:lin], b[:col]] } }
    end

    # O anel da vila da coluna do mapa (`recursos['vila_da_coluna']`), ou nil sem a vila → { fechado:, brechas: } (o que o
    # `GET …/vila` mostra). As peças vêm dos blocos em volta do centro.
    def da_vila(mapa, raio: RAIO_DA_VILA)
      vila = mapa&.recursos&.dig('vila_da_coluna')
      return nil unless vila.is_a?(Hash)

      pares = Servidores::Recursos.blocos_do_raio(mapa, vila['col'], vila['lin'], raio)
      pecas = mapa.mapa_blocos.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq).flat_map(&:objetos)
      feito = anel(pecas, centro: { 'col' => vila['col'], 'lin' => vila['lin'] }, raio: raio)
      feito.slice(:fechado, :brechas)
    end

    # o mapa do grupo que guarda a vila da coluna (ou nil)
    def mapa_da_vila(vila)
      vila&.mapas_em_blocos&.find_by("recursos ? 'vila_da_coluna'")
    end

    # O morador já foi salvo? É o que destrava o ofício dele (a estaca é do Tomé, a tocha de poste é do Bruno, R4): o
    # morador existe no mapa e o estado não é `trancado`. Sem a vila da coluna, falso.
    def morador_salvo?(mapa, id)
      moradores = mapa&.recursos&.dig('vila_da_coluna', 'moradores')
      return false unless moradores.is_a?(Array)

      moradores.any? { |m| m['id'] == id.to_s && m['estado'] != 'trancado' }
    end

    # O morador está NA VILA, de pé (R6): `morando` ou `trabalhando` (nem trancado, nem caído, nem fugido). É o "o Tomé perto"
    # das armas da classe: a carpintaria provisória só funciona com ele em casa.
    def morador_presente?(mapa, id)
      moradores = mapa&.recursos&.dig('vila_da_coluna', 'moradores')
      return false unless moradores.is_a?(Array)

      moradores.any? { |m| m['id'] == id.to_s && %w[morando trabalhando].include?(m['estado']) }
    end

    # (col, lin) está dentro do raio da vila da coluna? (Chebyshev, o mesmo `RAIO_DA_VILA` da paliçada)
    def na_vila?(mapa, col, lin, raio: RAIO_DA_VILA)
      vila = mapa&.recursos&.dig('vila_da_coluna')
      return false unless vila.is_a?(Hash) && col.is_a?(Integer) && lin.is_a?(Integer)

      [(col - vila['col'].to_i).abs, (lin - vila['lin'].to_i).abs].max <= raio
    end
  end
end
