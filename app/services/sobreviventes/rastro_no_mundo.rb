# frozen_string_literal: true

module Sobreviventes
  # O RASTRO no mundo (doc 52 §4 e §9.3, a C2): o teste de SAB (Sobrevivência) que acha as pegadas dos bichos do território
  # perto do herói (`rastreia!`) e o de SAB (Percepção) que fareja o bicho à vista, só a direção e a espécie (`fareja!`).
  # A conta pura (a trilha e a CD) é do `Sobreviventes::Rastro`; aqui só o dado, o clima, o chão e o que se guarda.
  #
  # O que se guarda no `tutorial['rastro']` do sobrevivente (o jsonb que já existe; sem migration): a última falha
  # (`falha`: minuto, col, lin) e até que minuto ele está rastreando (`rastreando_ate`).
  module RastroNoMundo
    module_function

    Recusa = Caca::Recusa
    CONFIG = Rastro::CONFIG
    MAXIMO_DE_PEGADAS = 200
    # as 8 fatias da bússola, do norte (lin diminui) para o leste (col cresce), em sentido horário
    DIRECOES = %w[n ne e se s so o no].freeze
    PERTO = 5

    # → { rastro: { total:, natural:, rolagem_id:, minuto:, pegadas: [{ col:, lin:, especie:, idade_min:, dc:, dl:, cd: }],
    #               (vantagem_de:, leitura: só com a ficha) } }
    # `ficha`: o hash do `Patrulheiro.le` (quem rola é a ficha: SAB, PB e perícia dela; o Explorador Natural no terreno favorito
    # dobra o PB, avisa do perigo e lê o rastro; as bestas, ou a Marca no bicho marcado, dão vantagem). Sem ela, como na C2.
    # `leitura`: [{ especie:, quantos:, tamanho:, idade_min: }], só se o herói está num terreno favorito.
    def rastreia!(sobrevivente, mapa:, col:, lin:, minuto:, mundo:, luz: false, ator: nil, ficha: nil)
      sobrevivente.with_lock do
        CacaNoMundo.de_pe!(sobrevivente)
        falha = estado(sobrevivente)['falha']
        confere_a_espera!(falha, col, lin, minuto)

        explorador = Patrulheiro.no_terreno?(ficha, zona_da_celula(mapa, col, lin))
        marca = ficha && MagiaDaCaca.marca_ativa(sobrevivente, minuto)
        ativas = { 'marca' => marca }.compact
        vantagem_de = ficha && (ficha['bestas'] ? 'inimigo_favorito' : (marca ? 'marca' : nil))
        dado = rola(sobrevivente, mapa, mundo, minuto, 'survival', "rastreia:mapa-#{mapa.id}:c-#{col}-#{lin}", 'rastro', col, lin,
                    ficha: ficha, especialista: explorador, vantagem_de: vantagem_de)
        # a Marca só dá vantagem nas pegadas do território do bicho MARCADO: nas outras vale o primeiro dos dois d20
        achadas = acha(sobrevivente, mapa, col, lin, minuto, luz).select do |p|
          com_vantagem = vantagem_de.nil? || Patrulheiro.vantagem_no_rastro?(ficha, ativas, especie: p[:especie], territorio: p[:territorio])
          (com_vantagem ? dado.total : sem_a_vantagem(dado)) >= p[:cd]
        end
        # (doc 52 C3, D27) o sangue de bicho ferido é visível a todos: fica mesmo se o teste falhou
        sangue = sangue_perto(sobrevivente, mapa, col, lin, minuto, luz)
        guarda!(sobrevivente, 'falha' => achadas.empty? ? { 'minuto' => minuto, 'col' => col, 'lin' => lin } : nil,
                              'rastreando_ate' => minuto + CONFIG.fetch('minutos_do_teste'), 'alerta' => explorador ? true : nil)
        rastro = { total: dado.total, natural: dado.detalhe['natural'], rolagem_id: dado.id, minuto: minuto,
                   pegadas: (sangue + achadas.map { |p| p.except(:territorio) }).sort_by { |p| [p[:idade_min], p[:lin], p[:col]] }
                                                                                .first(MAXIMO_DE_PEGADAS) }
        rastro[:vantagem_de] = vantagem_de if vantagem_de
        rastro[:leitura] = leitura(achadas, mapa, minuto) if explorador
        { rastro: rastro }
      end
    end

    # → { faro: { achou: false, motivo: 'chuva' | 'nada' } } sem rolar, ou
    #   { faro: { achou:, total:, natural:, cd:, rolagem_id:, (especie:, direcao:, distancia: só se achou) } }
    # Com a ficha rola por ela (Percepção); a Marca no bicho marcado dá vantagem; o Explorador no terreno dobra o PB.
    def fareja!(sobrevivente, mapa:, col:, lin:, minuto:, mundo:, ator: nil, ficha: nil)
      sobrevivente.with_lock do
        CacaNoMundo.de_pe!(sobrevivente)
        return { faro: { achou: false, motivo: 'chuva' } } if chuva(sobrevivente, minuto) != Termica::SEM_CHUVA

        alvo = o_bicho_marcado(sobrevivente, mapa, col, lin, minuto) || o_bicho_mais_perto(mapa, col, lin, minuto)
        return { faro: { achou: false, motivo: 'nada' } } unless alvo

        cd = CONFIG.fetch('faro_fortes').include?(alvo['especie']) ? CONFIG.fetch('faro_cd_forte') : CONFIG.fetch('faro_cd')
        marcado = ficha && Patrulheiro.na_marca?(MagiaDaCaca.marca_ativa(sobrevivente, minuto), alvo: alvo['id'])
        dado = rola(sobrevivente, mapa, mundo, minuto, 'perception', "fareja:mapa-#{mapa.id}:c-#{col}-#{lin}", 'faro', col, lin, cd: cd,
                    ficha: ficha, especialista: Patrulheiro.no_terreno?(ficha, zona_da_celula(mapa, col, lin)),
                    vantagem_de: marcado ? 'marca' : nil)
        faro = { achou: dado.total >= cd, total: dado.total, natural: dado.detalhe['natural'], cd: cd, rolagem_id: dado.id }
        if faro[:achou]
          faro = faro.merge(especie: alvo['especie'], direcao: direcao(alvo['col'] - col, alvo['lin'] - lin),
                            distancia: Caca.distancia(col, lin, alvo['col'], alvo['lin']) <= PERTO ? 'perto' : 'longe')
        end
        { faro: faro }
      end
    end

    # D9: quem rastreia não vigia (a Percepção passiva do herói para notar o perigo só vale fora do teste). O Explorador Natural
    # no terreno favorito fica alerta ao perigo mesmo rastreando (`alerta`, guardado pelo `rastreia!`).
    def vigia?(sobrevivente, minuto)
      return true if estado(sobrevivente)['alerta'] == true

      ate = estado(sobrevivente)['rastreando_ate']
      !(ate.is_a?(Integer) && minuto < ate)
    end

    def estado(sobrevivente)
      (sobrevivente.tutorial || {}).fetch('rastro', nil) || {}
    end

    def guarda!(sobrevivente, mudancas)
      sobrevivente.update!(tutorial: (sobrevivente.tutorial || {}).merge('rastro' => estado(sobrevivente).merge(mudancas).compact))
    end

    def confere_a_espera!(falha, col, lin, minuto)
      return unless falha.is_a?(Hash)

      espera = CONFIG.fetch('espera_falha_min') - (minuto - falha['minuto'])
      return unless espera.positive? && Caca.distancia(col, lin, falha['col'], falha['lin']) < CONFIG.fetch('longe_da_falha_cel')

      raise Recusa, "procure noutro lugar ou espere #{espera} min"
    end

    # o d20 de SAB + a perícia (a proficiência do sobrevivente) menos a exaustão; uma chave por lugar e minuto.
    # Com a `ficha` (o hash do `Patrulheiro.le`) o SAB, o PB e a perícia são os dela; `especialista` dobra o PB (Explorador Natural); a chave do dado NÃO leva a ficha (a rolagem é idempotente pela chave);
    # `vantagem_de` ('inimigo_favorito' | 'marca') rola 2d20 e fica o maior, e fica gravada no `contexto` da rolagem.
    def rola(sobrevivente, mapa, mundo, minuto, pericia, chave, causa, col, lin, cd: nil, ficha: nil, especialista: false, vantagem_de: nil)
      if ficha
        atributo = ficha.fetch('mod_sab')
        proficiencia = ficha.fetch('proficiencia')
        proficiente = ficha.fetch(pericia == 'survival' ? 'sobrevivencia' : 'percepcao')
      else
        atributo = sobrevivente.modificador('wis')
        proficiencia = sobrevivente.proficiencia
        proficiente = sobrevivente.proficiente?(pericia)
      end
      contexto = { 'mundo_id' => mundo.id, 'sobrevivente_id' => sobrevivente.id, 'mapa_id' => mapa.id, 'causa' => causa,
                   'minuto' => minuto, 'col' => col, 'lin' => lin }
      contexto['vantagem_de'] = vantagem_de if vantagem_de
      # a ficha só no contexto: a chave do d20 não muda por mandar ou não o `sheet_id` (o mesmo minuto e célula, o mesmo natural)
      contexto.merge!('ficha_nivel' => ficha.fetch('nivel'), 'ficha_mod_sab' => ficha.fetch('mod_sab'), 'ficha_pb' => ficha.fetch('proficiencia'),
                      'especialista' => especialista) if ficha
      Dados::Teste.call(
        chave: "#{chave}:min-#{minuto}:sob-#{sobrevivente.id}", atributo: atributo, proficiencia: proficiencia, proficiente: proficiente,
        especialista: especialista, situacional: Necessidades.penalidade_d20(sobrevivente.exaustao), cd: cd,
        vantagem: vantagem_de ? 'vantagem' : 'normal', fonte: :hmac, contexto: contexto,
      )
    end

    # o total do mesmo teste SEM a vantagem: o primeiro dos dois d20 mais o que o teste somou (a Marca só ajuda no bicho marcado)
    def sem_a_vantagem(dado)
      d = dado.detalhe
      dado.dados.first['rolagens'].first + d['atributo'] + d['proficiencia'] + d['situacional']
    end

    # A leitura do Explorador Natural: por espécie achada, quantos passaram (o bando de cada território), o tamanho e há quanto
    # tempo (a pegada mais fresca). [{ especie:, quantos:, tamanho:, idade_min: }]
    def leitura(achadas, mapa, minuto)
      semente = mapa.semente.to_i
      achadas.reject { |p| p[:sangue] }.group_by { |p| p[:especie] }.map do |especie, pegadas|
        quantos = pegadas.map { |p| p[:territorio] }.uniq.sum { |gx, gy| PopulacaoDaFauna.populacao(especie, gx, gy, semente, minuto)['quantos'] }
        { especie: especie, quantos: quantos, tamanho: Caca.especie(especie).dig('abate', 'porte') || 'miudo',
          idade_min: pegadas.map { |p| p[:idade_min] }.min }
      end.sort_by { |l| [l[:idade_min], l[:especie]] }
    end

    # a zona da grade do bloco na célula (nil fora do mapa)
    def zona_da_celula(mapa, col, lin)
      mapa.mapa_blocos.find_by(bc: col.div(MapaBloco::LADO), bl: lin.div(MapaBloco::LADO))&.na_grade('zona', col, lin)
    end

    # as pegadas na janela de `raio_ativo` em volta do herói, com a CD de cada uma: [{ col:, lin:, especie:, idade_min:, dc:, dl:, cd:,
    # territorio: [gx, gy] (interno: a leitura do Explorador conta por território; não vai na resposta) }]
    def acha(sobrevivente, mapa, col, lin, minuto, luz)
      raio = CONFIG.fetch('raio_ativo')
      semente = mapa.semente.to_i
      momento = Mundo::Relogio.momento(minuto)
      clima, desde = o_clima(sobrevivente, minuto, momento[:estacao])
      blocos = {}
      territorios_perto(mapa, col, lin).flat_map do |especie, gx, gy|
        Rastro.trilha(especie, gx, gy, semente, minuto, CONFIG.fetch('horas')).filter_map do |p|
          next if ((p['col'] - col)**2) + ((p['lin'] - lin)**2) > raio * raio

          bloco = blocos.fetch([p['col'].div(MapaBloco::LADO), p['lin'].div(MapaBloco::LADO)]) do |chave|
            blocos[chave] = mapa.mapa_blocos.find_by(bc: chave[0], bl: chave[1])
          end
          next unless bloco&.tem_a_celula?(p['col'], p['lin']) && bloco.na_grade('colisao', p['col'], p['lin']) != 'agua'

          cd = Rastro.cd(chao: bloco.chao_da_celula(p['col'], p['lin']), idade_min: p['idadeMin'], sangue: false, clima: clima,
                         desde_o_clima_min: desde, noite: momento[:periodo] == 'noite', luz: luz == true,
                         zona: bloco.na_grade('zona', p['col'], p['lin']), estacao: momento[:estacao])
          { col: p['col'], lin: p['lin'], especie: especie, idade_min: p['idadeMin'], dc: p['dc'], dl: p['dl'], cd: cd, territorio: [gx, gy] } if cd
        end
      end
    end

    # os pontos de sangue dos bichos na janela do herói, com a CD de cada um (já com o -5): [{ ..., sangue: true }]
    def sangue_perto(sobrevivente, mapa, col, lin, minuto, luz)
      raio = CONFIG.fetch('raio_ativo')
      momento = Mundo::Relogio.momento(minuto)
      clima, desde = o_clima(sobrevivente, minuto, momento[:estacao])
      blocos = {}
      # o bicho que fugiu longe leva o sangue: a caixa cobre o rastro inteiro (40 pontos, um a cada 2 células)
      folga = raio + (EncontroDaCaca::SANGUE_MAXIMO * EncontroDaCaca::SANGUE_A_CADA)
      bichos_na_caixa(mapa, col, lin, folga).flat_map do |b|
        (b['sangue'].is_a?(Array) ? b['sangue'] : []).filter_map do |p|
          idade = minuto - p['minuto'].to_i
          next if idade.negative? || idade > CONFIG.fetch('horas') * 60 || ((p['col'] - col)**2) + ((p['lin'] - lin)**2) > raio * raio

          bloco = blocos.fetch([p['col'].div(MapaBloco::LADO), p['lin'].div(MapaBloco::LADO)]) do |chave|
            blocos[chave] = mapa.mapa_blocos.find_by(bc: chave[0], bl: chave[1])
          end
          next unless bloco&.tem_a_celula?(p['col'], p['lin'])

          cd = Rastro.cd(chao: bloco.chao_da_celula(p['col'], p['lin']), idade_min: idade, sangue: true, clima: clima,
                         desde_o_clima_min: desde, noite: momento[:periodo] == 'noite', luz: luz == true,
                         zona: bloco.na_grade('zona', p['col'], p['lin']), estacao: momento[:estacao])
          { col: p['col'], lin: p['lin'], especie: b['especie'], idade_min: idade, dc: 0, dl: 0, cd: cd, sangue: true } if cd
        end
      end
    end

    # os pares distintos [especie, gx, gy] dos bichos de território nos blocos da caixa do herói
    def territorios_perto(mapa, col, lin)
      maior = PopulacaoDaFauna.com_territorio.values.map { |r| r.dig('territorio', 'raio_cel') }.max.to_i
      folga = maior + CONFIG.fetch('raio_ativo') + Servidores::Fauna::RAIO_DA_TOCA
      bichos_na_caixa(mapa, col, lin, folga).filter_map do |b|
        [b['especie'], *b['territorio']] if b['territorio'].is_a?(Array) && b['territorio'].size == 2 && PopulacaoDaFauna.com_territorio.key?(b['especie'])
      end.uniq
    end

    def bichos_na_caixa(mapa, col, lin, folga)
      pares = Servidores::Recursos.blocos_do_raio(mapa, col, lin, folga)
      mapa.mapa_blocos.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq).flat_map do |bloco|
        bloco.objetos.select { |o| o['tipo'] == MapaBloco::BICHO }
      end
    end

    # (doc 52 C5) a Marca de pé aponta o bicho: se ele está vivo, à vista e no raio do faro, o faro vai nele e não no mais perto
    def o_bicho_marcado(sobrevivente, mapa, col, lin, minuto)
      id = MagiaDaCaca.marca_ativa(sobrevivente, minuto)&.fetch('alvo', nil)
      return nil if id.blank?

      raio = CONFIG.fetch('raio_faro')
      semente = mapa.semente.to_i
      bichos_na_caixa(mapa, col, lin, raio).find do |b|
        b['id'] == id && b['estado'] == 'vivo' && Caca.distancia(col, lin, b['col'], b['lin']) <= raio && PopulacaoDaFauna.a_vista?(b, semente, minuto)
      end
    end

    def o_bicho_mais_perto(mapa, col, lin, minuto)
      raio = CONFIG.fetch('raio_faro')
      semente = mapa.semente.to_i
      bichos_na_caixa(mapa, col, lin, raio)
        .select { |b| b['estado'] == 'vivo' && Caca.distancia(col, lin, b['col'], b['lin']) <= raio && PopulacaoDaFauna.a_vista?(b, semente, minuto) }
        .min_by { |b| [Caca.distancia(col, lin, b['col'], b['lin']), b['id']] }
    end

    def chuva(sobrevivente, minuto)
      Termica.chuva(sobrevivente.vila.clima, minuto)
    end

    # ['firme' | 'chuva' | 'neve', minutos desde que começou]; no inverno a chuva é neve (CASA)
    def o_clima(sobrevivente, minuto, estacao)
      return ['firme', nil] if chuva(sobrevivente, minuto) == Termica::SEM_CHUVA

      inicio = sobrevivente.vila.clima['desde']
      [estacao == 'inverno' ? 'neve' : 'chuva', inicio.is_a?(Integer) ? minuto - inicio : nil]
    end

    # a direção da bússola de (dc, dl): a lin cresce para o sul, a col cresce para o leste; 8 fatias de 45 graus
    def direcao(dc, dl)
      graus = Math.atan2(dc, -dl) * 180 / Math::PI
      DIRECOES[((graus + 22.5) / 45).floor % 8]
    end
  end
end
