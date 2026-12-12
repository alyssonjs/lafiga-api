# frozen_string_literal: true

module Sobreviventes
  # A COLETA MANUAL e o CRAFTING PESSOAL (L1.12; `sobrevivencia.md` §4.9, §4.10 e §4.12; o DMG p. 111): as regras PURAS,
  # sem banco. O que se coleta, o que dá, a CD do forrageio pela abundância do lugar, a carga e o que cada receita gasta.
  # Os números moram em `config/mundo/coleta.json`; o front tem o espelho (`front-lafiga/src/jogo/regras/coleta.ts`) e os
  # dois passam pelos MESMOS casos, `config/mundo/coleta_casos.json`.
  #
  # Só inteiros (gramas, minutos, segundos). O dado vem de fora (o `natural` do d20 e o `d6` do rendimento): quem rola é
  # o serviço, pela fonte `hmac` (plano D11).
  #
  # - **O graveto, a pedra, a fibra e a lenha** saem sem teste (§4.9).
  # - **A fruta e a raiz** pelo forrageio: SAB (Sobrevivência) contra a abundância da ZONA da célula (CD 10 farta, 15
  #   escassa, 20 quase nada); no sucesso, (1d6 + SAB) porções de 500 g, no mínimo 1, metade fruta e metade raiz (a
  #   fruta leva a sobra). A exaustão tira 2 por nível (RC-15). O 20 e o 1 naturais não passam nem falham sozinhos.
  # - **A carga:** FOR × 7 kg (o "FOR × 15 libras ≈ FOR × 7 kg" do §4.12); acima disso não se pega nem se fabrica.
  # - **A receita** gasta tudo o que `entra` e, quando há `uma_de`, a primeira alternativa que o inventário cobre.
  module Coleta
    module_function

    # a recusa da regra (o controller responde 422 com a mensagem)
    class Recusa < StandardError; end

    CONFIG = JSON.parse(File.read(Rails.root.join('config/mundo/coleta.json'))).freeze
    CATEGORIA = CONFIG.fetch('categoria')
    ESTACAO = CONFIG.fetch('estacao')
    ITENS = CONFIG.fetch('itens').index_by { |i| i.fetch('api_index') }.freeze
    COLETAVEIS = CONFIG.fetch('coletaveis').freeze
    RECEITAS = CONFIG.fetch('receitas').index_by { |r| r.fetch('item') }.freeze
    CD_POR_ABUNDANCIA = CONFIG.fetch('cd_por_abundancia').freeze
    ABUNDANCIA_POR_ZONA = CONFIG.fetch('abundancia_por_zona').freeze
    PORCAO_G = CONFIG.fetch('porcao_g')
    CARGA_G_POR_FOR = CONFIG.fetch('carga_g_por_for')
    AGUA = CONFIG.fetch('agua').freeze
    FONTES_DE_AGUA = AGUA.fetch('fontes').freeze
    GOLE_ML = AGUA.fetch('gole_ml')
    SEGURAR_S = CONFIG.fetch('segurar_s')
    # os modos de quem foi coletado: some do bloco, ou fica colhido (o arbusto sem fibra, sem fruta)
    AO_COLETAR = %w[some colhido].freeze
    # a perícia do forrageio (o PHB: Sobrevivência é de SAB)
    PERICIA = 'survival'
    # o que se arranca do chão COM FERRAMENTA (DD-186): a árvore, a pedra e a terra/areia da pá
    EXTRACOES = CONFIG.fetch('extracoes').freeze
    TESTE_DA_EXTRACAO = EXTRACOES.fetch('teste').freeze
    # o que a árvore e a pedra deixam no bloco (os mesmos campos do coletável colhido)
    EXTRAIVEIS = %w[arvore pedra].freeze

    def coletavel(nome)
      COLETAVEIS.fetch(nome.to_s) { raise ArgumentError, "coletável desconhecido: #{nome.inspect}" }
    end

    def abundancia(zona)
      ABUNDANCIA_POR_ZONA.fetch(zona.to_s) { raise ArgumentError, "zona desconhecida: #{zona.inspect}" }
    end

    def cd_do_forrageio(zona)
      CD_POR_ABUNDANCIA.fetch(abundancia(zona))
    end

    # As porções do sucesso: 1d6 + o modificador de SAB, no mínimo 1.
    def porcoes(d6:, mod_sab:)
      [d6 + mod_sab, 1].max
    end

    # As porções em fruta e raiz: a fruta leva a metade de cima.
    def divide(porcoes)
      { 'fruta' => (porcoes + 1) / 2, 'raiz' => porcoes / 2 }.reject { |_, n| n.zero? }
    end

    # O FORRAGEIO: o teste e o que dá. `d6` só conta no sucesso. `dobro`: o Explorador Natural no terreno favorito acha o dobro.
    def forrageio(natural:, d6:, mod_sab:, proficiente:, proficiencia:, exaustao:, zona:, dobro: false)
      cd = cd_do_forrageio(zona)
      total = natural + mod_sab + (proficiente ? proficiencia : 0) + Necessidades.penalidade_d20(exaustao)
      sucesso = total >= cd
      n = sucesso ? porcoes(d6: d6, mod_sab: mod_sab) * (dobro ? 2 : 1) : 0
      { 'abundancia' => abundancia(zona), 'cd' => cd, 'total' => total, 'sucesso' => sucesso, 'porcoes' => n,
        'da' => divide(n) }
    end

    # O que o coletável dá sem teste ({} para o do forrageio).
    def da(nome)
      coletavel(nome).fetch('da', {})
    end

    def forrageio?(nome)
      coletavel(nome)['forrageio'] == true
    end

    # O minuto de jogo em que o coletável volta, a partir do minuto da coleta.
    def volta_em(nome, minuto:)
      minuto + coletavel(nome).fetch('volta_min')
    end

    # A EXTRAÇÃO de um objeto do bloco com ferramenta (`tipo` arvore ou pedra; `variante` é a espécie ou o porte): a regra
    # { ferramenta:, da:, min:, max:, volta_min: }. Recusa a que a ferramenta não resolve (a anciã).
    def extracao(tipo, variante)
      regra = EXTRACOES.fetch(tipo.to_s)
      intervalo = regra.fetch(tipo.to_s == 'arvore' ? 'por_especie' : 'por_porte').fetch(variante.to_s) do
        raise ArgumentError, "#{tipo} desconhecido(a): #{variante.inspect}"
      end
      raise Recusa, regra.fetch('recusa_sem_corte') if intervalo.nil?

      { 'ferramenta' => regra.fetch('ferramenta'), 'recusa' => regra.fetch('recusa'), 'da' => regra.fetch('da'),
        'min' => intervalo.first, 'max' => intervalo.last, 'volta_min' => regra.fetch('volta_min') }
    end

    # O que a extração dá: o máximo no sucesso do teste, o mínimo na falha. → { 'lenha' => 4 }
    def extrai(tipo:, variante:, sucesso:)
      regra = extracao(tipo, variante)
      { regra['da'] => sucesso ? regra['max'] : regra['min'] }
    end

    # O que a pá tira do chão da célula (o nome da grade `chao`) e quanto: { 'terra' => 3 }; nil onde não se cava.
    def cava(chao:, sucesso:)
      regra = EXTRACOES.fetch('cava')
      material = regra.fetch('por_chao')[chao.to_s]
      return nil unless material

      minimo, maximo = regra.fetch('quantidade')
      { material => sucesso ? maximo : minimo }
    end

    # `bonus_g`: o que o companheiro carrega por quem ele segue (R8, `Companheiro::CARGA_G`)
    def carga_max_g(forca, bonus_g: 0)
      (forca * CARGA_G_POR_FOR) + bonus_g
    end

    # O inventário de `peso_g` ainda leva `mais_g` (o que se ganha menos o que se gasta)?
    def cabe?(peso_g:, mais_g:, forca:, bonus_g: 0)
      mais_g <= 0 || peso_g + mais_g <= carga_max_g(forca, bonus_g: bonus_g)
    end

    def fonte_de_agua?(agua)
      FONTES_DE_AGUA.include?(agua.to_s)
    end

    # O que a receita gasta do `inventario` ({ api_index => quantidade }): { pode, gasta, falta, alternativa }. A
    # `alternativa` é o índice em `uma_de` (nil sem alternativa); sem nenhuma que cubra, a falta conta a primeira.
    def fabrica(receita:, inventario:)
      opcoes = receita['uma_de'].presence || [nil]
      contas = opcoes.each_with_index.map do |opcao, i|
        gasta = soma(receita.fetch('entra', {}), opcao || {})
        falta = gasta.to_h { |item, n| [item, n - inventario.fetch(item, 0)] }.select { |_, n| n.positive? }
        { 'pode' => falta.empty?, 'gasta' => gasta, 'falta' => falta, 'alternativa' => opcao && i }
      end
      contas.find { |c| c['pode'] } || contas.first
    end

    # A fabricação em minutos de jogo: os segundos reais da receita no fator do mundo (para cima, no mínimo 1).
    def minutos(tempo_s:, fator:)
      Saude.minutos_de_jogo(tempo_s, fator)
    end

    def soma(a, b)
      a.merge(b) { |_, x, y| x + y }.sort.to_h
    end
  end
end
