# frozen_string_literal: true

module Sobreviventes
  # A COLETA e o CRAFTING no mundo (L1.12): o que muda o bloco, o inventário e a agenda. As contas são as de
  # `Sobreviventes::Coleta` (puras); aqui entram o dado (`hmac`, pela chave da coleta), o minuto de jogo de quem chama e
  # as travas. Nada de relógio da máquina nem de sorteio por conta própria (plano D11).
  #
  # - **Coletar** tira o coletável do bloco (ou o deixa colhido), põe o que deu no inventário e marca a VOLTA na agenda
  #   (`regenera`), tudo na mesma transação; o `bloco_mudou` sai depois do commit, para o grupo todo ver o graveto sumir.
  # - **A água** só numa célula de rio, riacho ou lagoa: beber um gole ou encher o cantil de casca.
  # - **Fabricar** gasta os ingredientes agora e marca a ENTREGA (`fabrica`) para daqui a `tempo_s` reais, no fator do
  #   mundo. Uma fabricação por vez.
  #
  # As travas, sempre nesta ordem: o sobrevivente, depois o bloco (a volta pela agenda só trava o bloco). O "de pé" se
  # confere de novo DENTRO da trava (`de_pe!`): o controller confere antes, mas uma hora gelada ou uma morte pela agenda
  # entre os dois deixaria o morto coletar.
  module ColetaNoMundo
    module_function

    Recusa = Coleta::Recusa

    # → { coleta:, bloco: }
    def coleta!(sobrevivente, mapa:, bc:, bl:, objeto_id:, minuto:, mundo:, ator: nil, ficha: nil)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        bloco = mapa.mapa_blocos.lock.find_by(bc: bc, bl: bl)
        raise Recusa, 'o bloco não existe' unless bloco

        objeto = bloco.objetos.find do |o|
          o['id'] == objeto_id.to_s && (o['tipo'] == MapaBloco::COLETAVEL || Coleta::EXTRAIVEIS.include?(o['tipo']))
        end
        raise Recusa, 'não há o que coletar aqui' unless objeto
        raise Recusa, "já foi colhido; volta no minuto #{objeto['volta_em']}" if objeto['colhido_em']
        next extrai!(sobrevivente, mapa, bloco, objeto, minuto: minuto, mundo: mundo, ator: ator) if Coleta::EXTRAIVEIS.include?(objeto['tipo'])

        nome = objeto['coletavel']
        if nome == 'arma_no_chao'
          ganha = { objeto.fetch('item') => 1 }
          cabe!(sobrevivente, Inventario.peso_g(ganha))
          Inventario.adiciona!(sobrevivente, ganha)
          tira_do_bloco!(bloco, objeto, 'some', minuto: minuto, volta_em: nil, ator: ator)
          next { coleta: { objeto_id: objeto['id'], coletavel: nome, ganhou: ganha, teste: nil,
                             ao_coletar: 'some', volta_em: nil },
                   bloco: { bc: bloco.bc, bl: bloco.bl, versao: bloco.versao } }
        end
        teste = Coleta.forrageio?(nome) ? forrageia(sobrevivente, mapa, bloco, objeto, minuto, mundo, ficha) : nil
        ganha = teste ? teste['da'] : Coleta.da(nome)
        cabe!(sobrevivente, Inventario.peso_g(ganha))

        Inventario.adiciona!(sobrevivente, ganha)
        volta_em = Coleta.volta_em(nome, minuto: minuto)
        modo = Coleta.coletavel(nome).fetch('ao_coletar')
        tira_do_bloco!(bloco, objeto, modo, minuto: minuto, volta_em: volta_em, ator: ator)
        marca_a_volta!(mundo, mapa, bloco, objeto, modo, minuto: minuto, volta_em: volta_em)
        { coleta: { objeto_id: objeto['id'], coletavel: nome, ganhou: ganha, teste: teste, ao_coletar: modo,
                    volta_em: volta_em },
          bloco: { bc: bloco.bc, bl: bloco.bl, versao: bloco.versao } }
      end
    end

    # A EXTRAÇÃO com ferramenta (DD-186): a árvore pede o machado e dá lenha; a pedra pede a picareta e dá pedra. A
    # ferramenta conta no INVENTÁRIO e não se gasta. Um teste (FOR + Atletismo, CD 10) decide o rendimento; ferramenta +
    # perícia = vantagem (RC-01). O objeto fica colhido e volta pela agenda, com os MESMOS `colhido_em`/`volta_em` do
    # coletável colhido. Dentro da trava do sobrevivente e do bloco que `coleta!` já tomou.
    def extrai!(sobrevivente, mapa, bloco, objeto, minuto:, mundo:, ator:)
      tipo = objeto['tipo']
      regra = Coleta.extracao(tipo, tipo == 'arvore' ? objeto['especie'] : objeto['porte'])
      raise Recusa, regra['recusa'] unless Inventario.quantidades(sobrevivente)[regra['ferramenta']].to_i.positive?

      teste = rola_a_extracao(sobrevivente, mapa, minuto, mundo, regra['ferramenta'], chave: "extrai:mapa-#{mapa.id}:#{objeto['id']}",
                                                                                      contexto: { 'objeto_id' => objeto['id'] })
      ganha = Coleta.extrai(tipo: tipo, variante: tipo == 'arvore' ? objeto['especie'] : objeto['porte'], sucesso: teste['sucesso'])
      cabe!(sobrevivente, Inventario.peso_g(ganha))
      Inventario.adiciona!(sobrevivente, ganha)
      volta_em = minuto + regra['volta_min']
      tira_do_bloco!(bloco, objeto, 'colhido', minuto: minuto, volta_em: volta_em, ator: ator)
      marca_a_volta!(mundo, mapa, bloco, objeto, 'colhido', minuto: minuto, volta_em: volta_em)
      { coleta: { objeto_id: objeto['id'], coletavel: tipo, ganhou: ganha, teste: teste, ao_coletar: 'colhido',
                  volta_em: volta_em },
        bloco: { bc: bloco.bc, bl: bloco.bl, versao: bloco.versao } }
    end

    # CAVAR com a pá (DD-186): a pá no inventário; o chão da célula diz o que sai (terra/lavrada → terra, areia → areia).
    # Mesma forma de resposta do `coleta!`; a célula não se esgota nesta versão.
    def cava!(sobrevivente, mapa:, col:, lin:, minuto:, mundo:)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        bloco = mapa.mapa_blocos.find_by(bc: col.div(MapaBloco::LADO), bl: lin.div(MapaBloco::LADO))
        raise Recusa, 'fora do mapa' unless bloco&.tem_a_celula?(col, lin)

        regra = Coleta::EXTRACOES.fetch('cava')
        raise Recusa, regra.fetch('recusa') unless Inventario.quantidades(sobrevivente)[regra.fetch('ferramenta')].to_i.positive?

        chao = bloco.chao_da_celula(col, lin)
        raise Recusa, regra.fetch('recusa_chao') unless Coleta.cava(chao: chao, sucesso: true)

        teste = rola_a_extracao(sobrevivente, mapa, minuto, mundo, regra.fetch('ferramenta'),
                                chave: "cava:mapa-#{mapa.id}:c-#{col}-#{lin}", contexto: { 'col' => col, 'lin' => lin })
        ganha = argila_da_beira(mapa, col, lin, chao, Coleta.cava(chao: chao, sucesso: teste['sucesso']))
        cabe!(sobrevivente, Inventario.peso_g(ganha))
        Inventario.adiciona!(sobrevivente, ganha)
        { cava: { col: col, lin: lin, chao: chao, ganhou: ganha, teste: teste } }
      end
    end

    # A ARGILA DO RIACHO (R7): a pá no barro da beira da água (terra ou lavrada, a beira de beber) dá argila no lugar da terra,
    # na mesma quantidade. A forja de pedra pede argila.
    def argila_da_beira(mapa, col, lin, chao, ganha)
      regra = Oficinas::ARGILA
      return ganha unless regra['chao'].include?(chao.to_s) && ganha.present? && fonte_na_beira(mapa, col, lin)

      { regra.fetch('item') => ganha.values.sum }
    end

    # O teste da extração: atributo + perícia contra a CD do `coleta.json`; quem tem a perícia e a ferramenta (a ferramenta
    # já foi conferida) rola com vantagem. Uma chave por objeto/célula e minuto: o mesmo pedido rola o mesmo dado.
    def rola_a_extracao(sobrevivente, mapa, minuto, mundo, ferramenta, chave:, contexto:)
      t = Coleta::TESTE_DA_EXTRACAO
      proficiente = sobrevivente.proficiente?(t.fetch('pericia'))
      vantagem = proficiente ? 'vantagem' : 'normal'
      d20 = Dados::Teste.call(
        chave: "#{chave}:min-#{minuto}:sob-#{sobrevivente.id}", atributo: sobrevivente.modificador(t.fetch('atributo')),
        proficiencia: Sobrevivente::PROFICIENCIA, proficiente: proficiente,
        situacional: Necessidades.penalidade_d20(sobrevivente.exaustao), cd: t.fetch('cd'), vantagem: vantagem, fonte: :hmac,
        contexto: contexto.merge('mundo_id' => mundo.id, 'sobrevivente_id' => sobrevivente.id, 'mapa_id' => mapa.id,
                                 'causa' => 'extracao', 'minuto' => minuto),
      )
      { 'cd' => t.fetch('cd'), 'natural' => d20.detalhe['natural'], 'total' => d20.total, 'sucesso' => d20.detalhe['sucesso'],
        'vantagem' => vantagem, 'ferramenta' => ferramenta, 'rolagem_id' => d20.id, 'chave' => d20.chave }
    end

    # A BEIRA (19/10, DD-184): o jogo mira a água PINTADA dos blocos (a margem desenhada), que sai até 2 células da grade
    # `agua` do gerador; a fonte vale no raio da beira em volta de (col, lin), a mais perto primeiro. → o tipo da água ou nil
    RAIO_DA_BEIRA = 2

    def fonte_na_beira(mapa, col, lin)
      blocos = {}
      raio = (-RAIO_DA_BEIRA..RAIO_DA_BEIRA).to_a
      raio.product(raio).sort_by { |dc, dl| [[dc.abs, dl.abs].max, dc.abs + dl.abs] }.each do |dc, dl|
        c = col + dc
        l = lin + dl
        next if c.negative? || l.negative?

        chave = [c.div(MapaBloco::LADO), l.div(MapaBloco::LADO)]
        bloco = blocos.fetch(chave) { blocos[chave] = mapa.mapa_blocos.find_by(bc: chave[0], bl: chave[1]) }
        next unless bloco&.tem_a_celula?(c, l)

        agua = bloco.na_grade('agua', c, l)
        return agua if Coleta.fonte_de_agua?(agua)
      end
      nil
    end

    # A ÁGUA na célula (col, lin), ou na beira dela: `beber` (um gole) ou `encher` (o cantil de casca vazio vira o cheio).
    def agua!(sobrevivente, mapa:, col:, lin:, acao:)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        bloco = mapa.mapa_blocos.find_by(bc: col.div(MapaBloco::LADO), bl: lin.div(MapaBloco::LADO))
        raise Recusa, 'fora do mapa' unless bloco&.tem_a_celula?(col, lin)

        agua = fonte_na_beira(mapa, col, lin)
        raise Recusa, 'não há água aqui' unless agua

        case acao.to_s
        when 'beber'
          sobrevivente.update!(agua_ml_hoje: sobrevivente.agua_ml_hoje + Coleta::GOLE_ML)
          { acao: 'beber', agua: agua, ml: Coleta::GOLE_ML }
        when 'encher'
          vazio, cheio = Coleta::AGUA.values_at('cantil_vazio', 'cantil_cheio')
          troca = { cheio => 1 }
          cabe!(sobrevivente, Inventario.peso_g(troca) - Inventario.peso_g(vazio => 1))
          raise Recusa, 'não há cantil vazio no inventário' unless Inventario.quantidades(sobrevivente)[vazio].to_i.positive?

          Inventario.tira!(sobrevivente, vazio => 1)
          Inventario.adiciona!(sobrevivente, troca)
          { acao: 'encher', agua: agua, encheu: cheio }
        else
          raise Recusa, 'a ação é beber ou encher'
        end
      end
    end

    # → a fabricação marcada { receita:, gastou:, pronto_em: }
    def fabrica!(sobrevivente, api_index:, minuto:, mundo:, mapa: nil, col: nil, lin: nil)
      receita = CraftingRecipe.pessoais.joins(:result_item).includes(:result_item, ingredients: :ingredient_item)
                              .find_by(items: { api_index: api_index.to_s })
      raise Recusa, 'receita desconhecida' unless receita

      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        raise Recusa, 'já está fabricando' if fabricando(sobrevivente, mundo)
        Ocupacao.confere!(mundo, sobrevivente, minuto)

        regra = CatalogoDaColeta.como_regra(receita)
        confere_o_morador!(sobrevivente, Coleta::RECEITAS.dig(regra['item'], 'exige'), col: col, lin: lin)
        confere_as_ferramentas!(sobrevivente, Coleta::RECEITAS.dig(regra['item'], 'exige'))
        confere_estacao!(regra['estacao'], mapa, col, lin, minuto) if ESTACOES_NO_MAPA.include?(regra['estacao'])
        confere_o_tome!(sobrevivente) if regra['estacao'] == 'carpintaria'
        conta = Coleta.fabrica(receita: regra, inventario: Inventario.quantidades(sobrevivente))
        raise Recusa, "falta #{conta['falta'].map { |api, n| "#{n} #{api}" }.join(', ')}" unless conta['pode']

        # `saem` (coleta.json): a receita que rende mais de 1 por feitura (a estaca rende 2 por lenha)
        sai = { receita.result_item.api_index => Coleta::RECEITAS.dig(regra['item'], 'saem') || 1 }
        # `teste` (coleta.json): o d20 do ofício (curtir, defumar). O grau (`mult_sucesso`, GDD rolagens-e-trabalho §4) multiplica
        # o que sai, arredondado para baixo; a entrada se gasta sempre (com 1 unidade a falha rende 0 e a entrada se perde)
        teste = testa_a_receita(sobrevivente, regra['item'], minuto, mundo)
        sai = sai.transform_values { |n| (n * teste[:mult]).floor } if teste
        sai = sai.select { |_, n| n.positive? }

        cabe!(sobrevivente, Inventario.peso_g(sai) - Inventario.peso_g(conta['gasta']))
        Inventario.tira!(sobrevivente, conta['gasta'])
        pronto_em = minuto + Coleta.minutos(tempo_s: receita.tempo_s, fator: mundo.fator)
        if sai.empty?
          # nada a entregar (a falha com 1 unidade): o tempo corre, o herói fica ocupado e a entrada já se perdeu
          Ocupacao.marca!(mundo, sobrevivente, ate: pronto_em, causa: "fabrica:#{regra['item']}", desde: minuto)
          next { receita: regra['item'], gastou: conta['gasta'], desde: minuto, pronto_em: pronto_em, teste: teste.except(:mult), grau: teste[:grau], sai: {} }
        end
        evento = Mundo::Agenda::Marca.call(
          mundo, minuto: pronto_em, tipo: Mundo::Agenda::Fabrica::TIPO,
          chave: "#{prefixo_da_fabricacao(sobrevivente)}min-#{minuto}:#{regra['item']}",
          dados: { 'sobrevivente_id' => sobrevivente.id, 'sai' => sai, 'gastou' => conta['gasta'], 'desde' => minuto },
        )
        # a chave já existia: a fabricação igual do MESMO minuto já foi entregue (o `fabricando` não a vê mais). O
        # `Marca` devolveria o evento velho, e o `tira!` acima gastaria os itens sem entrega nenhuma: a recusa desfaz a
        # transação (os itens voltam) e o pedido do minuto seguinte ganha a sua chave
        raise Recusa, 'a fabricação igual deste instante já foi entregue; tente de novo num instante' unless evento.saved_change_to_id?

        feito = { receita: regra['item'], gastou: conta['gasta'], desde: minuto, pronto_em: pronto_em }
        feito.merge!(teste: teste.except(:mult), grau: teste[:grau], sai: sai) if teste
        feito
      end
    end

    # O d20 do ofício da receita (`teste` no coleta.json): o atributo, a ferramenta que soma a proficiência e, sem ela, o
    # `so_atributo` ou a `desvantagem`. → nil se a receita não tem teste; senão o teste do `TesteDeOficio` com `:sai` (o que
    # sai na FALHA, de `na_falha`) e a `ferramenta`.
    def testa_a_receita(sobrevivente, item, minuto, mundo)
      regra = Coleta::RECEITAS.dig(item, 'teste')
      return nil unless regra

      tem = TesteDeOficio.tem_ferramenta?(sobrevivente, regra['ferramenta'])
      vantagem = !tem && regra['sem_proficiencia'] == 'desvantagem' ? 'desvantagem' : 'normal'
      contexto = { 'mundo_id' => mundo.id, 'sobrevivente_id' => sobrevivente.id, 'causa' => "oficio:#{item}", 'minuto' => minuto }
      t = TesteDeOficio.rola(sobrevivente, chave: "oficio:#{item}:min-#{minuto}:sob-#{sobrevivente.id}", contexto: contexto,
                                           atributo: regra['atributo'], cd: regra['cd'], proficiente: tem, vantagem: vantagem)
      grau, mult = TesteDeOficio.grau(t[:margem])
      t.merge(ferramenta: tem ? regra['ferramenta'] : nil, grau: grau, mult: mult)
    end

    # A receita de OFÍCIO (R4): `exige: { morador:, recusa: }` pede que o morador já tenha sido salvo na vila da coluna do
    # grupo (`Palicada.morador_salvo?`); sem a vila, ou com ele ainda trancado, a recusa é a da receita. A de ARMA (R6) pede
    # `moradores: [...]` (todos em casa, `morando`/`trabalhando`) e `na_vila: true` (quem fabrica está dentro do raio da vila:
    # a carpintaria provisória); a `morador` simples segue como era.
    def confere_o_morador!(sobrevivente, exige, col: nil, lin: nil)
      return unless exige

      mapa = Palicada.mapa_da_vila(sobrevivente.vila)
      recusa = exige.fetch('recusa')
      raise Recusa, recusa if exige['morador'] && !Palicada.morador_salvo?(mapa, exige['morador'])
      raise Recusa, recusa unless Array(exige['moradores']).all? { |id| Palicada.morador_presente?(mapa, id) }
      raise Recusa, recusa if exige['na_vila'] && !Palicada.na_vila?(mapa, col, lin)
    end

    # `exige.ferramentas` (R7): itens que têm de estar no INVENTÁRIO de quem fabrica e não se gastam (montar a forja pede a
    # picareta e a pá). A recusa é a da receita.
    #
    # `exige.proficiente_em` (a armadilha de caça, C4): a proficiência na ferramenta do PHB (SRD 5.2.1 p. 97: fabrica-se com as
    # Ferramentas de funileiro), a mesma que o `TesteDeOficio` lê.
    def confere_as_ferramentas!(sobrevivente, exige)
      return unless exige

      if exige['proficiente_em'] && !TesteDeOficio.tem_ferramenta?(sobrevivente, exige['proficiente_em'])
        raise Recusa, exige.fetch('recusa')
      end
      return unless exige['ferramentas']

      tem = Inventario.quantidades(sobrevivente)
      raise Recusa, exige.fetch('recusa') unless Array(exige['ferramentas']).all? { |api| tem[api].to_i.positive? }
    end

    # a carpintaria é do Tomé (R7): as receitas dela só andam com ele em casa (`morando` ou `trabalhando`)
    RECUSA_DO_TOME = 'o Tomé ainda não está na vila: a carpintaria é dele'

    def confere_o_tome!(sobrevivente)
      mapa = Palicada.mapa_da_vila(sobrevivente.vila)
      raise Recusa, RECUSA_DO_TOME unless Palicada.morador_presente?(mapa, 'tome')
    end

    # as estações que são uma PEÇA no mapa, perto de quem fabrica (a `nenhuma` é na mão)
    ESTACOES_NO_MAPA = %w[fogueira bancada carpintaria varal_de_curtir].freeze
    RECUSA_DA_ESTACAO = { 'fogueira' => 'precisa de uma fogueira acesa perto', 'bancada' => 'precisa da bancada perto',
                          'carpintaria' => 'precisa da carpintaria perto',
                          'varal_de_curtir' => 'precisa do varal de curtir perto' }.freeze
    PECA_DA_ESTACAO = { 'fogueira' => Termica::FOGUEIRA_PECA, 'bancada' => Termica::BANCADA,
                        'carpintaria' => Termica::CARPINTARIA, 'varal_de_curtir' => Termica::VARAL }.freeze
    RAIO_DA_ESTACAO = 2

    # A estação das receitas perto de (col, lin): a `fogueira` é a peça ACESA no minuto; a `bancada` e a `carpintaria` são a peça
    # posta (sem estado aceso). Ambas até o raio 2 (Chebyshev) da célula mais perto da pegada da peça.
    def confere_estacao!(estacao, mapa, col, lin, minuto)
      recusa = RECUSA_DA_ESTACAO.fetch(estacao)
      raise Recusa, recusa unless mapa && col.is_a?(Integer) && lin.is_a?(Integer) &&
                               col.between?(0, mapa.width - 1) && lin.between?(0, mapa.height - 1)

      peca = PECA_DA_ESTACAO.fetch(estacao)
      blocos = mapa.mapa_blocos.na_janela(col.div(MapaBloco::LADO), lin.div(MapaBloco::LADO), 1).lock
      perto = blocos.flat_map(&:objetos).any? do |o|
        o['tipo'] == MapaBloco::PECA && o['peca'] == peca && (estacao != 'fogueira' || Termica.acesa?(o, minuto)) &&
          Acampamento.pegada(o).any? { |c, l| [(c - col).abs, (l - lin).abs].max <= RAIO_DA_ESTACAO }
      end
      raise Recusa, recusa unless perto
    end

    # a fabricação que ainda não entregou (ou nil)
    def fabricando(sobrevivente, mundo)
      evento = mundo.eventos.pendentes.where(tipo: Mundo::Agenda::Fabrica::TIPO)
                    .where('chave LIKE ?', "#{prefixo_da_fabricacao(sobrevivente)}%").order(:minuto).first
      evento && { receita: evento.dados['sai'].keys.first, desde: evento.dados['desde'], pronto_em: evento.minuto }
    end

    def prefixo_da_fabricacao(sobrevivente)
      "#{Mundo::Agenda::Fabrica::TIPO}:sob-#{sobrevivente.id}:"
    end

    # A ENTREGA da fabricação (o handler `fabrica`): o item entra no inventário, mesmo acima da carga (o que entra foi
    # contado na hora do pedido) e mesmo no corpo de quem morreu no meio.
    def entrega!(sobrevivente, sai, minuto: nil)
      sobrevivente.with_lock { Inventario.adiciona!(sobrevivente, sai, minuto: minuto) }
    end

    # A VOLTA do coletável (o handler `regenera`): o que sumiu volta ao bloco; o colhido deixa de estar. Só esta coleta:
    # se o objeto já voltou ou foi colhido de novo, nada muda. → :voltou, :ja_estava ou :bloco_cheio
    def devolve!(mapa_id:, bc:, bl:, objeto:, modo:, colhido_em:)
      bloco = MapaBloco.lock.find_by(battle_map_id: mapa_id, bc: bc, bl: bl)
      return :sem_bloco unless bloco

      objetos = bloco.objetos.deep_dup
      atual = objetos.find { |o| o['id'] == objeto['id'] }
      if modo == 'some'
        return :ja_estava if atual

        objetos << objeto
      else
        return :ja_estava unless atual && atual['colhido_em'] == colhido_em

        atual.except!('colhido_em', 'volta_em')
      end
      bloco.objetos = objetos
      bloco.versao += 1
      bloco.avisa_depois_do_commit!
      # o bloco que não aceita a volta (o teto de objetos) não para a agenda: a volta se perde, e o resultado diz
      bloco.save ? :voltou : :bloco_cheio
    end

    # Põe um coletável no bloco da célula (as ferramentas de dev; depois, o gerador).
    def poe!(mapa, col:, lin:, coletavel:, ator: nil)
      Coleta.coletavel(coletavel)
      mapa.garante_blocos!([[col.div(MapaBloco::LADO), lin.div(MapaBloco::LADO)]])
      bloco = mapa.mapa_blocos.lock.find_by(bc: col.div(MapaBloco::LADO), bl: lin.div(MapaBloco::LADO))
      raise Recusa, 'fora do mapa' unless bloco&.tem_a_celula?(col, lin)

      objeto = { 'id' => "coletavel-#{coletavel}-#{col}-#{lin}", 'tipo' => MapaBloco::COLETAVEL,
                 'coletavel' => coletavel.to_s, 'col' => col, 'lin' => lin }
      raise Recusa, 'já há um coletável igual nesta célula' if bloco.objetos.any? { |o| o['id'] == objeto['id'] }

      bloco.objetos = bloco.objetos + [objeto]
      bloco.versao += 1
      bloco.avisa_depois_do_commit!(ator: ator)
      raise Recusa, bloco.errors.full_messages.join('; ') unless bloco.save

      { objeto: objeto, bloco: { bc: bloco.bc, bl: bloco.bl, versao: bloco.versao } }
    end

    # O forrageio no arbusto: SAB (Sobrevivência) contra a abundância da zona da célula; o rendimento só no sucesso. O
    # Forasteiro (o Andarilho, `design/ui/README.md` §4.4) rola com vantagem: 2d20, fica o maior (o `natural` é o mantido).
    # Com a `ficha` (o hash do `Patrulheiro.le`, doc 52 C5) rola pelos números dela (SAB, PB, Sobrevivência); no terreno favorito
    # o PB dobra e as porções também (o Explorador Natural: `explorador` na resposta).
    def forrageia(sobrevivente, mapa, bloco, objeto, minuto, mundo, ficha = nil)
      zona = bloco.na_grade('zona', objeto['col'], objeto['lin'])
      explorador = Patrulheiro.no_terreno?(ficha, zona)
      chave = "coleta:mapa-#{mapa.id}:#{objeto['id']}:min-#{minuto}:sob-#{sobrevivente.id}"
      contexto = { 'mundo_id' => mundo.id, 'sobrevivente_id' => sobrevivente.id, 'mapa_id' => mapa.id,
                   'objeto_id' => objeto['id'], 'causa' => 'forrageio', 'minuto' => minuto }
      # a ficha só no contexto: a chave do d20 não muda por mandar ou não o `sheet_id`
      contexto.merge!('ficha_nivel' => ficha.fetch('nivel'), 'ficha_mod_sab' => ficha.fetch('mod_sab'), 'explorador' => explorador) if ficha
      mod_sab = ficha ? ficha.fetch('mod_sab') : sobrevivente.modificador('wis')
      pb = ficha ? ficha.fetch('proficiencia') : Sobrevivente::PROFICIENCIA
      proficiente = ficha ? ficha.fetch('sobrevivencia') : sobrevivente.proficiente?(Coleta::PERICIA)
      vantagem = Antecedente.vantagem_no_forrageio?(sobrevivente.antecedente) ? 'vantagem' : 'normal'
      d20 = Dados::Teste.call(
        chave: chave, atributo: mod_sab, proficiencia: pb, proficiente: proficiente, especialista: explorador,
        situacional: Necessidades.penalidade_d20(sobrevivente.exaustao), cd: Coleta.cd_do_forrageio(zona),
        vantagem: vantagem, fonte: :hmac, contexto: contexto,
      )
      d6 = d20.detalhe['sucesso'] ? Dados::Rola.call(expressao: '1d6', chave: "#{chave}:rendimento", fonte: :hmac, contexto: contexto).total : 0
      conta = Coleta.forrageio(natural: d20.detalhe['natural'], d6: d6, mod_sab: mod_sab, proficiente: proficiente,
                               proficiencia: explorador ? pb * 2 : pb, exaustao: sobrevivente.exaustao, zona: zona, dobro: explorador)
      conta.merge('zona' => zona, 'natural' => d20.detalhe['natural'], 'd6' => d20.detalhe['sucesso'] ? d6 : nil,
                  'vantagem' => vantagem, 'explorador' => explorador,
                  'rolagem_id' => d20.id, 'chave' => d20.chave)
    end

    # o sobrevivente está de pé (dentro da trava, já recarregado pelo `with_lock`)
    def de_pe!(sobrevivente)
      raise Recusa, 'o sobrevivente não está de pé' unless Saude.de_pe?(sobrevivente)
    end

    def cabe!(sobrevivente, mais_g)
      return if Coleta.cabe?(peso_g: sobrevivente.peso_g, mais_g: mais_g, forca: sobrevivente.atributos.fetch('str'),
                            bonus_g: Companheiro.bonus_g(sobrevivente))

      raise Recusa, 'acima da carga'
    end

    def tira_do_bloco!(bloco, objeto, modo, minuto:, volta_em:, ator:)
      bloco.objetos = if modo == 'some'
                        bloco.objetos.reject { |o| o['id'] == objeto['id'] }
                      else
                        bloco.objetos.map { |o| o['id'] == objeto['id'] ? o.merge('colhido_em' => minuto, 'volta_em' => volta_em) : o }
                      end
      bloco.versao += 1
      bloco.avisa_depois_do_commit!(ator: ator)
      bloco.save!
    end

    # a chave leva o BLOCO: o `MapaBloco` só garante o id único dentro do bloco, e dois objetos de id igual em blocos
    # diferentes, colhidos no mesmo minuto, ganhariam uma volta só (as chaves antigas, sem o bloco, ficam como estão: o
    # handler `regenera` lê o bloco dos `dados`)
    def marca_a_volta!(mundo, mapa, bloco, objeto, modo, minuto:, volta_em:)
      Mundo::Agenda::Marca.call(
        mundo, minuto: volta_em, tipo: Mundo::Agenda::Regenera::TIPO,
        chave: "#{Mundo::Agenda::Regenera::TIPO}:mapa-#{mapa.id}:b-#{bloco.bc}-#{bloco.bl}:#{objeto['id']}:min-#{minuto}",
        dados: { 'battle_map_id' => mapa.id, 'bc' => bloco.bc, 'bl' => bloco.bl, 'modo' => modo, 'colhido_em' => minuto,
                 'objeto' => objeto.except('colhido_em', 'volta_em') },
      )
    end
  end
end
