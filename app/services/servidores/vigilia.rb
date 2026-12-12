# frozen_string_literal: true

module Servidores
  # A VIGÍLIA DA VILA DA COLUNA (R8, dia 10; `roteiro-dos-dias.md` §14; DD-128, DD-131): o servidor é a fonte da verdade do TURNO
  # pelo minuto de jogo; o cliente só desenha (`front-lafiga/src/jogo/regras/postos.ts` é o espelho puro, conferido pelos
  # casos de `config/mundo/vigilia_casos.json` nos dois lados).
  #
  # - **A escala** (`escala`, porte exato de `escalaDaVigilia`): turnos de 2 h das 20h às 4h (4 por noite), 1 guarda por posto, os
  #   postos do portão primeiro, depois torres, depois passadiço; a fila dos moradores (pelo id) corre pelos turnos e pelas noites.
  # - **Os postos** (`postos`): o portão (`portao_da_palicada`) ganha 1 posto na célula de DENTRO (1 passo em direção ao centro da
  #   vila) e a torre (`torre_da_palicada`, peça do R7) 1 posto no centro dela. Sem torre ainda, só há o portão. O passadiço
  #   fica para quando existir a peça.
  # - **O rodízio** (`escala_da_vila`): com menos guardas que postos (hoje, 1 guarda só), a escala pura poria sempre o mesmo posto
  #   (o portão); aqui a lista de postos gira 1 a cada turno, então o único guarda alterna portão e torre pelas noites. A torre só
  #   conta com alguém no posto (`torres_guarnecidas`), como na DD-128. Fora da vigília o guarda descansa no `repouso`.
  # - **O guarda** é o morador `guarda` no estado `morando` (chega pelos `Andarilhos`).
  module Vigilia
    module_function

    INICIO_MIN = 20 * 60
    FIM_MIN = 4 * 60
    TURNO_MIN = 120
    TURNOS_DA_NOITE = ((24 * 60) - INICIO_MIN + FIM_MIN) / TURNO_MIN
    MINUTOS_NO_DIA = 24 * 60
    PRIORIDADE = { 'portao' => 0, 'torre' => 1, 'passadico' => 2 }.freeze
    GUARDA = 'guarda'
    TORRE = 'torre_da_palicada'

    # o turno da vigília no minuto do dia (0 = 20h–22h … 3 = 2h–4h), ou nil fora da vigília
    def turno(minuto_do_dia)
      m = minuto_do_dia % MINUTOS_NO_DIA
      return (m - INICIO_MIN) / TURNO_MIN if m >= INICIO_MIN
      return (m + MINUTOS_NO_DIA - INICIO_MIN) / TURNO_MIN if m < FIM_MIN

      nil
    end

    # a ESCALA do instante → { turno:, noite:, guardas: [{ posto:, morador: }] } (a mesma entrada dá a mesma saída). `moradores`
    # são ids; `postos` são hashes com 'id' e 'tipo' na ordem de entrada. `rodizio: true` gira os postos por turno.
    def escala(moradores, postos, minuto_do_dia, dia = 0, rodizio: false)
      t = turno(minuto_do_dia)
      m = minuto_do_dia % MINUTOS_NO_DIA
      noite = m < INICIO_MIN ? dia - 1 : dia
      ids = moradores.map(&:to_s).uniq.sort
      return { turno: t, noite: noite, guardas: [] } if t.nil? || ids.empty? || postos.empty?

      ordem = postos.each_with_index.sort_by { |p, i| [PRIORIDADE.fetch(p['tipo']), i] }.map(&:first)
      por_turno = [ids.size, ordem.size].min
      inicio = ((noite * TURNOS_DA_NOITE) + t) * por_turno
      ordem = ordem.rotate((((noite * TURNOS_DA_NOITE) + t) * por_turno) % ordem.size) if rodizio && por_turno < ordem.size
      guardas = ordem.first(por_turno).each_with_index.map { |p, k| { posto: p['id'], morador: ids[(inicio + k) % ids.size] } }
      { turno: t, noite: noite, guardas: guardas }
    end

    # os postos da vila: [{ 'id', 'tipo', 'col', 'lin' }] (o portão primeiro, na ordem de linha e coluna das peças)
    def postos(mapa)
      vila = mapa&.recursos&.dig('vila_da_coluna')
      return [] unless vila.is_a?(Hash)

      pares = Recursos.blocos_do_raio(mapa, vila['col'], vila['lin'], Sobreviventes::Palicada::RAIO_DA_VILA)
      pecas = mapa.mapa_blocos.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq).flat_map(&:objetos)
                  .select { |o| o['tipo'] == MapaBloco::PECA }
      portoes = pecas.select { |o| o['peca'] == Sobreviventes::Palicada::PORTAO }.sort_by { |o| [o['lin'], o['col']] }
      torres = pecas.select { |o| o['peca'] == TORRE }.sort_by { |o| [o['lin'], o['col']] }
      portoes.map { |o| posto_do_portao(o, vila) } + torres.map { |o| posto_da_torre(o) }
    end

    # o posto do portão: 1 passo para dentro (em direção ao centro da vila, pelo eixo de maior distância)
    def posto_do_portao(portao, vila)
      dc = vila['col'] - portao['col']
      dl = vila['lin'] - portao['lin']
      col, lin = dc.abs >= dl.abs ? [portao['col'] + (dc <=> 0), portao['lin']] : [portao['col'], portao['lin'] + (dl <=> 0)]
      { 'id' => "portao@#{portao['col']},#{portao['lin']}", 'tipo' => 'portao', 'col' => col, 'lin' => lin }
    end

    # o posto da torre: a célula do meio da pegada (o pé é o canto de baixo à esquerda)
    def posto_da_torre(torre)
      colunas = torre['colunas'] || 2
      linhas = torre['linhas'] || 2
      { 'id' => "torre@#{torre['col']},#{torre['lin']}", 'tipo' => 'torre',
        'col' => torre['col'] + ((colunas - 1) / 2), 'lin' => torre['lin'] - ((linhas - 1) / 2) }
    end

    # A GUARNIÇÃO de agora, como o `GET …/vila/moradores` entrega → { turno:, noite:, em_servico:, postos:, guardas:, torres_guarnecidas:,
    # repouso:, proximo_em: }. `guardas` leva a célula do posto (`col`, `lin`) e o tipo; vazio sem guarda `morando` ou fora da vigília.
    def guarnicao(mapa, minuto)
      vila = mapa&.recursos&.dig('vila_da_coluna')
      return nil unless vila.is_a?(Hash)

      lista = postos(mapa)
      livres = vila.fetch('moradores', []).select { |m| m['id'] == GUARDA && m['estado'] == 'morando' }.map { |m| m['id'] }
      e = escala(livres, lista, minuto % MINUTOS_NO_DIA, minuto.div(MINUTOS_NO_DIA), rodizio: true)
      por_id = lista.index_by { |p| p['id'] }
      guardas = e[:guardas].map do |g|
        p = por_id.fetch(g[:posto])
        { posto: g[:posto], morador: g[:morador], tipo: p['tipo'], col: p['col'], lin: p['lin'] }
      end
      { turno: e[:turno], noite: e[:noite], em_servico: !e[:turno].nil?,
        postos: lista.map { |p| p.symbolize_keys }, guardas: guardas,
        torres_guarnecidas: guardas.select { |g| g[:tipo] == 'torre' }.map { |g| g[:posto] },
        repouso: { col: vila['col'] + 2, lin: vila['lin'] }, proximo_em: proximo_turno(minuto) }
    end

    # a torre da vila tem alguém no posto agora? (o que a pressão e a defesa leem)
    def torre_guarnecida?(mapa, minuto)
      guarnicao(mapa, minuto)&.fetch(:torres_guarnecidas, [])&.any? || false
    end

    # o minuto de jogo em que o turno muda (de dia: o começo da vigília, às 20h)
    def proximo_turno(minuto)
      dia = minuto.div(MINUTOS_NO_DIA)
      m = minuto % MINUTOS_NO_DIA
      return (dia * MINUTOS_NO_DIA) + INICIO_MIN if m >= FIM_MIN && m < INICIO_MIN

      t = turno(m)
      inicio_da_noite = m >= INICIO_MIN ? (dia * MINUTOS_NO_DIA) + INICIO_MIN : ((dia - 1) * MINUTOS_NO_DIA) + INICIO_MIN
      inicio_da_noite + ((t + 1) * TURNO_MIN)
    end
  end
end
