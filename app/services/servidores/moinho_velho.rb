# frozen_string_literal: true

module Servidores
  # O MOINHO VELHO (R8, dia 7 do roteiro; `roteiro-dos-dias.md` §14): o celeiro, a oeste da vila da coluna, onde a Lia, a
  # agricultora, se escondeu com as sementes. Semeado pelo servidor como a vila da coluna (R2): NÃO muda o gerador nem a
  # semente do mundo; o lugar mora em `recursos['moinho_velho']`, o celeiro entra no bloco como a peça `celeiro` (5×5, sem
  # estado) e a Lia entra na lista dos moradores da vila (`recursos['vila_da_coluna']['moradores']`) no estado `escondida`.
  #
  # - **Onde**: a 70–110 células do centro da vila (`DISTANCIA`), de preferência a oeste (±45° de 180°); sem lugar, qualquer rumo;
  #   sem lugar a 110, alarga até 140 (`alargou`); sem lugar a 140, registra `moinho_velho_sem_lugar` e não tenta de novo.
  #   Sorteio determinístico: semente `'moinho-velho-v1'` + o mapa. Sem lobo: nada é posto em volta (a matilha da toca, a onda
  #   e os lobos da vila nascem em outros lugares; o raio do moinho não os recebe).
  # - **A distância** (decisão, Q5 de `quests.md`: "saídas curtas de 3–10 min reais"): a 4 células/s, 3–10 min seriam 700+
  #   células, mais que o mapa; a saída inteira (ir, achar, voltar com a comida, desvios) é que fica nos 3–10 min. A 70–110 da
  #   vila o trecho de ida é de ~20–30 s; o resto do tempo é achar a comida (2 porções) e voltar.
  # - **Espera os blocos** do raio ficarem semeados (como a vila e a toca); a primeira chamada com todos prontos semeia, as
  #   outras não fazem nada. Idempotente.
  module MoinhoVelho
    module_function

    ID = 'moinho-velho'
    ASSET = 'celeiro'
    CHAVE = 'moinho_velho'
    DISTANCIA = (70..110)
    DISTANCIA_MAXIMA = 140
    # o pátio: a pegada de 5×5 com 1 célula de folga em volta e 2 à frente (onde fica a porta)
    COLUNAS = 5
    LINHAS = 5
    LIA = { 'id' => 'lia', 'nome' => 'Lia', 'oficio' => 'agricultora' }.freeze

    # semeia o moinho e a Lia, se a vila existe e ainda não há → 0 (nada entra como coletável); com a trava do mapa do chamador
    def semeia!(mapa, ator: nil)
      vila = mapa.recursos['vila_da_coluna']
      return 0 unless vila.is_a?(Hash) && mapa.recursos[CHAVE].blank? && !mapa.recursos['moinho_velho_sem_lugar']

      [DISTANCIA.max, DISTANCIA_MAXIMA].each do |ate|
        pares = Recursos.blocos_do_raio(mapa, vila['col'], vila['lin'], ate + COLUNAS + 3)
        quadro = { bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq }
        return 0 unless mapa.mapa_blocos.where(quadro).where.not(recursos_versao: nil).count == pares.size

        blocos = mapa.mapa_blocos.lock.where(quadro).to_a
        livres = Recursos.vila_celulas_livres(mapa, blocos)
        achou = escolhe(mapa, vila, livres, ate)
        return grava!(mapa, blocos, achou, ator, alargou: ate > DISTANCIA.max) if achou
      end
      mapa.update!(recursos: mapa.recursos.merge('moinho_velho_sem_lugar' => DISTANCIA_MAXIMA))
      0
    end

    # falta semear o moinho? (a vila existe e ainda não há lugar nem registro de que não coube)
    def espera_semear?(mapa)
      mapa.recursos['vila_da_coluna'].is_a?(Hash) && mapa.recursos[CHAVE].blank? && !mapa.recursos['moinho_velho_sem_lugar']
    end

    # o lugar semeado ({ col, lin, porta: {col, lin}, … }) ou nil
    def lugar(mapa)
      mapa&.recursos&.dig(CHAVE)
    end

    # a ordem dos candidatos: do oeste (±45° de 180°) primeiro, depois o resto; cada grupo embaralhado pela semente
    def escolhe(mapa, vila, livres, ate)
      rng = Random.new(Recursos.semente(mapa, 'moinho-velho-v1'))
      vc = vila['col']
      vl = vila['lin']
      candidatos = (-ate..ate).step(3).flat_map do |dx|
        (-ate..ate).step(3).filter_map do |dy|
          d = Math.hypot(dx, dy)
          [vc + dx, vl + dy, d] if d >= DISTANCIA.min && d <= ate
        end
      end
      oeste, resto = candidatos.partition { |c, l, _| (180 - (Math.atan2(l - vl, c - vc).abs * 180 / Math::PI)).abs <= 45 }
      (oeste.shuffle(random: rng) + resto.shuffle(random: rng)).each do |cx, cy, d|
        return { 'col' => cx, 'lin' => cy, 'distancia' => d.round(1) } if patio_livre?(mapa, livres, cx, cy)
      end
      nil
    end

    # o pé (cx, cy) é o canto de baixo à esquerda; a pegada cresce para a direita e para cima
    def patio_livre?(mapa, livres, cx, cy)
      (cx - 1..cx + COLUNAS).all? do |col|
        (cy - LINHAS..cy + 2).all? do |lin|
          col.between?(0, mapa.width - 1) && lin.between?(0, mapa.height - 1) && livres.include?(lin * mapa.width + col)
        end
      end
    end

    def grava!(mapa, blocos, achou, ator, alargou:)
      col = achou['col']
      lin = achou['lin']
      bloco = blocos.find { |b| b.bc == col.div(MapaBloco::LADO) && b.bl == lin.div(MapaBloco::LADO) }
      celeiro = { 'id' => "peca-celeiro-#{col}-#{lin}", 'tipo' => MapaBloco::PECA, 'peca' => 'celeiro', 'col' => col, 'lin' => lin,
                  'posta_em' => 0, 'posta_por' => 0, 'colunas' => COLUNAS, 'linhas' => LINHAS }
      Recursos.grava!(bloco, [celeiro], ator)
      lugar = { 'id' => ID, 'col' => col, 'lin' => lin, 'asset' => ASSET, 'colunas' => COLUNAS, 'linhas' => LINHAS,
                'porta' => { 'col' => col + COLUNAS / 2, 'lin' => lin + 1 }, 'distancia' => achou['distancia'], 'morador' => LIA['id'] }
      lugar['alargou'] = true if alargou
      vila = mapa.recursos['vila_da_coluna']
      # a Lia: escondida no celeiro (sem casa; ganha a cama quando chega à vila)
      lia = LIA.merge('estado' => 'escondida', 'casa' => nil, 'local' => ID)
      moradores = vila.fetch('moradores', []).reject { |m| m['id'] == LIA['id'] } + [lia]
      mapa.update!(recursos: mapa.recursos.merge(CHAVE => lugar, 'vila_da_coluna' => vila.merge('moradores' => moradores)))
      0
    end
  end
end
