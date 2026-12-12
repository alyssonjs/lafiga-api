# frozen_string_literal: true

module Servidores
  # OS RECURSOS DO MUNDO DO SERVIDOR (DD-154): o servidor semeia os coletáveis de um bloco UMA VEZ, quando o chão do
  # gerador chega pela página do dono (`Servidores::Chao`). A conta é pela zona de cada célula (`config/mundo/recursos.json`,
  # `por_bloco`), determinística pela semente do mapa e pelo bloco, e só em célula livre (sem colisão, sem água, fora da
  # via e da falésia, sem outro objeto). Depois, a CLAREIRA: o mínimo da primeira noite num raio da entrada, posto quando
  # todos os blocos do raio já foram semeados. O que se coleta volta pela agenda de sempre (`ColetaNoMundo`); semear de
  # novo não acontece (o bloco guarda `recursos_versao`).
  module Recursos
    module_function

    REGRAS = JSON.parse(File.read(Rails.root.join('config/mundo/recursos.json'))).freeze
    VERSAO = REGRAS.fetch('versao')
    POR_BLOCO = REGRAS.fetch('por_bloco').freeze
    CLAREIRA = REGRAS.fetch('clareira').freeze
    AREA = MapaBloco::LADO * MapaBloco::LADO
    VOCAB = MapaBloco::VOCABULARIO_DAS_GRADES

    Celula = Struct.new(:col, :lin, :zona)

    # semeia os blocos [[bc, bl]] do mapa que ainda não foram e, se der, a clareira → quantos coletáveis entraram
    def semeia!(mapa, pares, ator: nil)
      quero = pares.to_set
      MapaBloco.transaction do
        blocos = mapa.mapa_blocos.lock.where(recursos_versao: nil, bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq)
        postos = blocos.select { |b| quero.include?([b.bc, b.bl]) }.sum { |b| semeia_o_bloco!(mapa, b, ator) }
        postos + semeia_a_clareira!(mapa, ator) + semeia_os_bichos!(mapa, ator) + Fauna.semeia!(mapa, ator: ator) +
          semeia_a_toca!(mapa) + semeia_o_guia!(mapa) + semeia_a_vila_da_coluna!(mapa, ator: ator) + MoinhoVelho.semeia!(mapa, ator: ator) +
          Sobreviventes::Oficinas.semeia_os_veios!(mapa, ator: ator)
      end
    end

    # guarda a entrada do mundo (a clareira), uma vez: a do gerador, que o dono manda com o chão
    def guarda_a_entrada!(mapa, entrada)
      return if entrada.blank? || mapa.recursos['entrada'].present?

      col = Integer(entrada['col'].to_s, 10)
      lin = Integer(entrada['lin'].to_s, 10)
      return unless col.between?(0, mapa.width - 1) && lin.between?(0, mapa.height - 1)

      mapa.update!(recursos: mapa.recursos.merge('entrada' => { 'col' => col, 'lin' => lin }))
    rescue ArgumentError, TypeError
      nil
    end

    def semeia_o_bloco!(mapa, bloco, ator)
      rng = Random.new(semente(mapa, "b-#{bloco.bc}-#{bloco.bl}"))
      todas = celulas(bloco)
      g = grades(bloco)
      livres = todas.select { |c| c.zona && livre?(bloco, g, c) }.group_by(&:zona)
      novos = []
      todas.group_by(&:zona).sort_by { |z, _| z.to_s }.each do |zona, da_zona|
        lista = (livres[zona] || []).shuffle(random: rng)
        POR_BLOCO.fetch(zona.to_s, {}).sort.each do |nome, por_bloco|
          esperado = por_bloco * da_zona.size / AREA.to_f
          quantos = esperado.floor + (rng.rand < esperado - esperado.floor ? 1 : 0)
          lista.shift(quantos).each { |c| novos << coletavel(nome, c) }
        end
      end
      grava!(bloco, novos, ator, recursos_versao: VERSAO)
      novos.size
    end

    def semeia_a_clareira!(mapa, ator)
      entrada = mapa.recursos['entrada']
      return 0 if entrada.blank? || mapa.recursos['clareira_versao']

      raio = CLAREIRA.fetch('raio')
      ec = entrada['col']
      el = entrada['lin']
      pares = blocos_do_raio(mapa, ec, el, raio)
      blocos = mapa.mapa_blocos.lock.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq)
                   .select { |b| pares.include?([b.bc, b.bl]) }
      return 0 unless blocos.size == pares.size && blocos.all?(&:recursos_versao)

      dentro = ->(col, lin) { (col - ec)**2 + (lin - el)**2 <= raio * raio }
      livres = blocos.flat_map do |b|
        g = grades(b)
        celulas(b).select { |c| dentro.call(c.col, c.lin) && livre?(b, g, c) }.map { |c| [b, c] }
      end
      livres.reject! { |_, c| c.col == ec && c.lin == el }
      livres.shuffle!(random: Random.new(semente(mapa, 'clareira')))
      ja = blocos.flat_map(&:objetos).select { |o| o['tipo'] == MapaBloco::COLETAVEL && dentro.call(o['col'], o['lin']) }
                 .group_by { |o| o['coletavel'] }
      novos = Hash.new { |h, b| h[b] = [] }
      CLAREIRA.fetch('minimo').sort.each do |nome, minimo|
        livres.shift([minimo - ja.fetch(nome, []).size, 0].max).each { |b, c| novos[b] << coletavel(nome, c) }
      end
      novos.each { |b, lista| grava!(b, lista, ator) }
      mapa.update!(recursos: mapa.recursos.merge('clareira_versao' => VERSAO))
      novos.values.sum(&:size)
    end

    # O anel dos bichos em volta da entrada: só depois de todo o chão do raio chegar. Uma vez por ESPÉCIE e por mapa
    # (`bichos_semeados`; o mapa semeado antes da lista só tinha o cervo): a espécie que ganha arte entra nos mapas de hoje.
    def semeia_os_bichos!(mapa, ator)
      entrada = mapa.recursos['entrada']
      return 0 if entrada.blank?

      semeadas = mapa.recursos['bichos_semeados'] || (mapa.recursos['bichos_versao'] ? %w[cervo] : [])
      especies = Sobreviventes::Caca::ESPECIES.select { |nome, regra| regra['semeia'] == true && !semeadas.include?(nome) }
      return 0 if especies.empty?

      raio = especies.keys.map { |nome| Sobreviventes::Caca::ANEL.fetch(nome).fetch('ate_cel') }.max
      return 0 unless raio

      ec, el = entrada.values_at('col', 'lin')
      pares = blocos_do_raio(mapa, ec, el, raio)
      blocos = mapa.mapa_blocos.lock.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq)
                   .select { |b| pares.include?([b.bc, b.bl]) }
      return 0 unless blocos.size == pares.size && blocos.all?(&:recursos_versao)

      grades_por_bloco = blocos.to_h { |b| [b, grades(b)] }
      novos = Hash.new { |h, b| h[b] = [] }
      especies.sort.each do |nome, regra|
        # a semente por espécie: o anel sai igual semeando junto ou depois
        rng = Random.new(semente(mapa, "bichos-#{nome}-v#{Sobreviventes::Caca::ANEL_VERSAO}"))
        anel = Sobreviventes::Caca::ANEL.fetch(nome)
        candidatas = blocos.flat_map do |b|
          g = grades_por_bloco.fetch(b)
          celulas(b).filter_map do |c|
            distancia2 = (ec - c.col)**2 + (el - c.lin)**2
            de = anel.fetch('de_cel')
            ate = anel.fetch('ate_cel')
            [b, c] if distancia2.between?(de * de, ate * ate) && livre?(b, g, c)
          end
        end.shuffle(random: rng)
        candidatas.first(anel.fetch('quantos')).each do |b, c|
          novos[b] << Sobreviventes::CacaNoMundo.novo_bicho(nome, c.col, c.lin, regra)
          grades_por_bloco.fetch(b)['ocupadas'] << [c.col, c.lin]
        end
      end
      novos.each { |b, lista| grava!(b, lista, ator) }
      mapa.update!(recursos: mapa.recursos.merge('bichos_versao' => Sobreviventes::Caca::ANEL_VERSAO,
                                                 'bichos_semeados' => (semeadas + especies.keys).uniq.sort))
      novos.values.sum(&:size)
    end

    # A toca não é objeto do bloco: fica no mapa, uma vez, inclusive nos mapas com bichos já semeados.
    def semeia_a_toca!(mapa)
      entrada = mapa.recursos['entrada']
      return 0 if entrada.blank? || mapa.recursos['toca'].present?

      ec, el = entrada.values_at('col', 'lin')
      pares = blocos_do_raio(mapa, ec, el, 90)
      blocos = mapa.mapa_blocos.lock.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq)
                   .select { |b| pares.include?([b.bc, b.bl]) }
      return 0 unless blocos.size == pares.size && blocos.all?(&:recursos_versao)

      # o covil nunca cai num refúgio da mata (doc 50 §8): a clareira escondida é o lugar de acampar em paz
      refugios = Sobreviventes::Matilha.refugios_do_mapa(mapa)
      candidatas = blocos.flat_map do |b|
        g = grades(b)
        celulas(b).select do |c|
          distancia2 = (ec - c.col)**2 + (el - c.lin)**2
          distancia2.between?(60**2, 90**2) && livre?(b, g, c) && !Sobreviventes::Matilha.no_refugio?(c.col, c.lin, refugios)
        end
      end
      celula = candidatas.shuffle(random: Random.new(semente(mapa, 'toca-lobo-v1'))).first
      return 0 unless celula

      mapa.update!(recursos: mapa.recursos.merge('toca' => { 'col' => celula.col, 'lin' => celula.lin }))
      0
    end

    # A Vau é um ponto do mapa, sem objeto no bloco; mapas antigos a recebem na primeira leitura do tutorial.
    def semeia_o_guia!(mapa)
      entrada = mapa.recursos['entrada']
      return 0 if entrada.blank? || mapa.recursos['guia'].present?

      ec, el = entrada.values_at('col', 'lin')
      pares = blocos_do_raio(mapa, ec, el, 5)
      blocos = mapa.mapa_blocos.lock.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq)
                   .select { |b| pares.include?([b.bc, b.bl]) }
      return 0 unless blocos.size == pares.size && blocos.all?(&:recursos_versao)

      candidatas = blocos.flat_map do |b|
        g = grades(b)
        celulas(b).select do |c|
          distancia2 = (ec - c.col)**2 + (el - c.lin)**2
          distancia2.between?(2**2, 5**2) && livre?(b, g, c) &&
            ![mapa.recursos.dig('toca', 'col'), mapa.recursos.dig('toca', 'lin')].eql?([c.col, c.lin])
        end
      end
      celula = candidatas.shuffle(random: Random.new(semente(mapa, 'guia-vau-v1'))).first
      return 0 unless celula

      mapa.update!(recursos: mapa.recursos.merge('guia' => { 'col' => celula.col, 'lin' => celula.lin }))
      0
    end

    # ───────────────────────────── a vila da coluna (R2, DD-188) ─────────────────────────────

    # O que mora na vila: 3 casas de 4×4 (o pé no canto de baixo à esquerda, como toda peça), a porta na frente (uma célula
    # abaixo do pé, uma à direita) e um miolo livre entre elas. Os deslocamentos são do centro da vila.
    VILA_CASA_ASSET = 'casa_com_chamine_pequena'
    VILA_CASAS = [[-10, -2], [7, -2], [-2, -9]].freeze
    VILA_MIOLO = 3
    VILA_MORADORES = [
      { 'id' => 'tome', 'nome' => 'Tomé', 'oficio' => 'construtor' },
      { 'id' => 'ise', 'nome' => 'Dona Ise', 'oficio' => 'ferreira' },
      { 'id' => 'bruno', 'nome' => 'Bruno', 'oficio' => 'coureiro' },
    ].freeze
    VILA_DISTANCIA = (60..120)
    VILA_DISTANCIA_MAXIMA = 140
    VILA_RAIO_DO_PATIO = 14
    VILA_LOBOS = [[2, 8], [2, 8], [15, 25]].freeze

    # A vila da coluna é do MAPA (`recursos['vila_da_coluna']`), uma vez: o centro a 60–120 células da entrada, de preferência
    # a leste (±45°), com o pátio livre para as 3 casas e o miolo. As casas entram nos blocos como peças (`casa`, abrigo como o
    # alpendre), os 3 marcos de pedra também (`marco`, 1×1, na linha da entrada à vila, a ~20 células entre si) e os lobos entram
    # pelo `novo_bicho` (2 junto da vila, 1 mais longe; `vila_da_coluna: true` os tira da matilha). Espera os blocos do raio
    # (como a toca); sem lugar a 120, alarga até 140 (`alargou`); sem lugar a 140, registra (`vila_da_coluna_sem_lugar`).
    def semeia_a_vila_da_coluna!(mapa, ator: nil)
      entrada = mapa.recursos['entrada']
      return 0 if entrada.blank? || mapa.recursos['vila_da_coluna'].present? || mapa.recursos['vila_da_coluna_sem_lugar']

      ec, el = entrada.values_at('col', 'lin')
      [VILA_DISTANCIA.max, VILA_DISTANCIA_MAXIMA].each do |ate|
        pares = blocos_do_raio(mapa, ec, el, ate + VILA_RAIO_DO_PATIO)
        # a contagem barata antes de carregar o terreno de dezenas de blocos (o raio é um retângulo de blocos)
        quadro = { bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq }
        return 0 unless mapa.mapa_blocos.where(quadro).where.not(recursos_versao: nil).count == pares.size

        blocos = mapa.mapa_blocos.lock.where(quadro).to_a

        livres = vila_celulas_livres(mapa, blocos)
        centro = vila_escolhe_o_centro(mapa, ec, el, livres, ate)
        return vila_grava!(mapa, blocos, livres, centro, ator, alargou: ate > VILA_DISTANCIA.max) if centro
      end
      mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna_sem_lugar' => VILA_DISTANCIA_MAXIMA))
      0
    end

    # as células livres dos blocos prontos, como índices lin * largura + col
    def vila_celulas_livres(mapa, blocos)
      blocos.each_with_object(Set.new) do |b, livres|
        g = grades(b)
        celulas(b).each { |c| livres << (c.lin * mapa.width + c.col) if livre?(b, g, c) }
      end
    end

    # a ordem dos candidatos: do leste (±45°) primeiro, depois o resto; cada grupo embaralhado pela semente
    def vila_escolhe_o_centro(mapa, ec, el, livres, ate)
      rng = Random.new(semente(mapa, 'vila-da-coluna-v1'))
      candidatos = (-ate..ate).step(4).flat_map do |dx|
        (-ate..ate).step(4).filter_map do |dy|
          d = Math.hypot(dx, dy)
          [ec + dx, el + dy, d] if d >= VILA_DISTANCIA.min && d <= ate
        end
      end
      leste, resto = candidatos.partition { |c, l, _| (Math.atan2(l - el, c - ec).abs * 180 / Math::PI) <= 45 }
      (leste.shuffle(random: rng) + resto.shuffle(random: rng)).each do |cx, cy, d|
        return { 'col' => cx, 'lin' => cy, 'distancia' => d } if vila_patio_livre?(mapa, livres, cx, cy)
      end
      nil
    end

    # o pátio: a pegada de cada casa com uma célula de folga (e duas na frente, onde fica a porta) e o miolo
    def vila_patio_livre?(mapa, livres, cx, cy)
      livre = ->(col, lin) { col.between?(0, mapa.width - 1) && lin.between?(0, mapa.height - 1) && livres.include?(lin * mapa.width + col) }
      miolo = (-VILA_MIOLO..VILA_MIOLO).all? { |dy| (-VILA_MIOLO..VILA_MIOLO).all? { |dx| livre.call(cx + dx, cy + dy) } }
      miolo && VILA_CASAS.all? do |dx, dy|
        (cx + dx - 1..cx + dx + 4).all? { |col| (cy + dy - 4..cy + dy + 2).all? { |lin| livre.call(col, lin) } }
      end
    end

    def vila_grava!(mapa, blocos, livres, centro, ator, alargou:)
      cx, cy = centro.values_at('col', 'lin')
      por_celula = blocos.to_h { |b| [[b.bc, b.bl], b] }
      novos = Hash.new { |h, b| h[b] = [] }
      no_bloco = ->(col, lin) { por_celula.fetch([col.div(MapaBloco::LADO), lin.div(MapaBloco::LADO)]) }
      ocupadas = Set.new

      casas = VILA_CASAS.each_with_index.map do |(dx, dy), i|
        col = cx + dx
        lin = cy + dy
        regra = Sobreviventes::Termica::PECAS.fetch(Sobreviventes::Termica::CASA)
        novos[no_bloco.call(col, lin)] << { 'id' => "peca-casa-#{col}-#{lin}", 'tipo' => MapaBloco::PECA,
                                           'peca' => Sobreviventes::Termica::CASA, 'col' => col, 'lin' => lin,
                                           'posta_em' => 0, 'posta_por' => 0,
                                           'lugares' => regra['lugares'], 'faixas' => regra['faixas'],
                                           'colunas' => regra['colunas'], 'linhas' => regra['linhas'], 'camas' => 0 }
        (col..col + regra['colunas'] - 1).each { |c| (lin - regra['linhas'] + 1..lin).each { |l| ocupadas << [c, l] } }
        { 'col' => col, 'lin' => lin, 'asset' => VILA_CASA_ASSET, 'porta' => { 'col' => col + 1, 'lin' => lin + 1 },
          'morador' => VILA_MORADORES.fetch(i)['id'] }
      end

      marcos = vila_marcos(mapa, livres, centro, ocupadas)
      marcos.each do |m|
        novos[no_bloco.call(m['col'], m['lin'])] << { 'id' => "peca-marco-#{m['col']}-#{m['lin']}", 'tipo' => MapaBloco::PECA,
                                                     'peca' => Sobreviventes::Termica::MARCO, 'col' => m['col'], 'lin' => m['lin'],
                                                     'posta_em' => 0, 'posta_por' => 0, 'colunas' => 1, 'linhas' => 1 }
        ocupadas << [m['col'], m['lin']]
      end
      lobos = vila_lobos(mapa, rng: Random.new(semente(mapa, 'vila-da-coluna-lobos-v1')), livres: livres, centro: centro, ocupadas: ocupadas)
      lobos.each { |l| novos[no_bloco.call(l['col'], l['lin'])] << l }

      novos.each { |b, lista| grava!(b, lista, ator) }
      vila = { 'col' => cx, 'lin' => cy, 'casas' => casas, 'marcos' => marcos,
               'moradores' => VILA_MORADORES.each_with_index.map { |m, i| m.merge('estado' => 'trancado', 'casa' => i) } }
      vila['alargou'] = true if alargou
      mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => vila))
      0
    end

    # os 3 marcos na linha da entrada à vila: o 1º a 20 da entrada e os outros de 20 em 20 (ou o que couber antes do pátio)
    def vila_marcos(mapa, livres, centro, ocupadas)
      ec, el = mapa.recursos['entrada'].values_at('col', 'lin')
      cx, cy = centro.values_at('col', 'lin')
      distancia = Math.hypot(cx - ec, cy - el)
      ultimo = [60, distancia - VILA_RAIO_DO_PATIO].min
      passos = [20, (20 + ultimo) / 2.0, ultimo]
      passos.each_with_index.map do |t, i|
        ponto = [(ec + (cx - ec) * t / distancia).round, (el + (cy - el) * t / distancia).round]
        col, lin = vila_celula_livre_perto(mapa, livres, ponto, ocupadas) || ponto
        { 'col' => col, 'lin' => lin, 'id' => "marco-#{i + 1}" }
      end
    end

    # a célula livre mais perto do ponto (até 6 células), fora das casas
    def vila_celula_livre_perto(mapa, livres, ponto, ocupadas)
      (0..6).each do |r|
        (-r..r).each do |dy|
          (-r..r).each do |dx|
            next unless dx.abs == r || dy.abs == r

            col = ponto[0] + dx
            lin = ponto[1] + dy
            next unless col.between?(0, mapa.width - 1) && lin.between?(0, mapa.height - 1)
            return [col, lin] if livres.include?(lin * mapa.width + col) && !ocupadas.include?([col, lin])
          end
        end
      end
      nil
    end

    # os 3 lobos: 2 a ≤ 8 do centro e 1 a 15–25, em célula livre fora das casas
    def vila_lobos(mapa, rng:, livres:, centro:, ocupadas:)
      cx, cy = centro.values_at('col', 'lin')
      regra = Sobreviventes::Caca.especie('lobo')
      usadas = ocupadas.dup
      VILA_LOBOS.each_with_index.filter_map do |(de, ate), i|
        candidatas = (cy - ate..cy + ate).flat_map { |lin| (cx - ate..cx + ate).map { |col| [col, lin] } }
        candidatas.select! do |col, lin|
          d = Math.hypot(col - cx, lin - cy)
          d >= de && d <= ate && col.between?(0, mapa.width - 1) && lin.between?(0, mapa.height - 1) &&
            livres.include?(lin * mapa.width + col) && !usadas.include?([col, lin])
        end
        col, lin = candidatas.shuffle(random: rng).first
        next unless col

        usadas << [col, lin]
        Sobreviventes::CacaNoMundo.novo_bicho('lobo', col, lin, regra).merge('id' => "bicho-lobo-vila-#{i + 1}-#{mapa.id}", 'vila_da_coluna' => true)
      end
    end

    # as células do bloco, com a zona (o nome) de cada uma
    def celulas(bloco)
      zona = Base64.strict_decode64(bloco.terreno.dig('grades', 'zona').to_s)
      (0...bloco.linhas).flat_map do |y|
        (0...bloco.colunas).map do |x|
          Celula.new(bloco.bc * MapaBloco::LADO + x, bloco.bl * MapaBloco::LADO + y, VOCAB['zona'][zona.getbyte(y * bloco.colunas + x).to_i])
        end
      end
    end

    # o que diz se a célula está livre: as grades em bytes e as células com objeto
    def grades(bloco)
      %w[colisao agua via nivel].to_h { |n| [n, Base64.strict_decode64(bloco.terreno.dig('grades', n).to_s)] }
                                 .merge('ocupadas' => bloco.objetos.to_set { |o| [o['col'], o['lin']] })
    end

    # livre: colisão `livre`, água `seco`, via `nada`, fora da falésia e sem outro objeto na célula
    def livre?(bloco, g, celula)
      i = (celula.lin - bloco.bl * MapaBloco::LADO) * bloco.colunas + (celula.col - bloco.bc * MapaBloco::LADO)
      return false unless g['colisao'].getbyte(i).to_i.zero? && g['agua'].getbyte(i).to_i.zero? && g['via'].getbyte(i).to_i.zero?
      return false unless (g['nivel'].getbyte(i).to_i & MapaBloco::FALESIA).zero?

      !g['ocupadas'].include?([celula.col, celula.lin])
    end

    def coletavel(nome, celula)
      { 'id' => "coletavel-#{nome}-#{celula.col}-#{celula.lin}", 'tipo' => MapaBloco::COLETAVEL, 'coletavel' => nome,
        'col' => celula.col, 'lin' => celula.lin }
    end

    def grava!(bloco, novos, ator, **atributos)
      bloco.assign_attributes(atributos)
      return bloco.save! if novos.empty?

      bloco.objetos = bloco.objetos + novos
      bloco.versao += 1
      bloco.avisa_depois_do_commit!(ator: ator)
      bloco.save!
    end

    def blocos_do_raio(mapa, col, lin, raio)
      l = MapaBloco::LADO
      bcs = ([col - raio, 0].max.div(l))..([col + raio, mapa.width - 1].min.div(l))
      bls = ([lin - raio, 0].max.div(l))..([lin + raio, mapa.height - 1].min.div(l))
      bls.flat_map { |bl| bcs.map { |bc| [bc, bl] } }
    end

    def semente(mapa, chave)
      Digest::SHA256.hexdigest("recursos:v#{VERSAO}:#{mapa.semente}:#{chave}")[0, 15].to_i(16)
    end
  end
end
