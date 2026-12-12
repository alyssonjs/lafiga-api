# frozen_string_literal: true

module Sobreviventes
  # O ABATE da carcaça (doc 52 §0.1, C4): carnear, esfolar, tirar o veneno e o troféu. A carcaça fica no bloco (o bicho
  # `abatido` com o `abate` dele) até a agenda repovoar; cada ação rola o seu teste e leva o que cabe na carga, o resto
  # fica na carcaça. Quem chama (`CacaNoMundo.abate!`) já travou o sobrevivente e o bloco e grava o `bicho` devolvido.
  #
  # O `abate` do bicho: `{ 'desde' => minuto da 1ª ação, 'estacao', 'carne_resta', 'banha', 'feito' => [ações],
  # 'teste_carnear' => o teste que decidiu a carne (guardado: só se rola uma vez) }`.
  module Abate
    module_function

    Recusa = Caca::Recusa
    CONFIG = Caca::CONFIG.fetch('abate').freeze
    NO_CORPO = Caca::CONFIG.fetch('estacao_no_corpo').freeze
    ACOES = %w[carnear esfolar veneno trofeu].freeze

    # → [bicho com o `abate` novo, { acao:, teste:, ganho:, minutos:, resta:, estado:, envenenado: }, primeira (a 1ª ação da carcaça)]
    def faz!(sobrevivente, bicho, acao:, minuto:, mundo:, mapa_id:)
      acao = acao.to_s
      raise Recusa, 'ação de abate desconhecida' unless ACOES.include?(acao)

      regra = Caca.especie(bicho['especie'])['abate']
      raise Recusa, 'esta carcaça não rende nada' if regra.blank?

      exige_a_lamina!(sobrevivente)
      primeira = bicho['abate'].blank?
      estado = bicho['abate'] || novo_estado(bicho, regra, minuto)
      ctx = { sobrevivente: sobrevivente, bicho: bicho, regra: regra, minuto: minuto, mundo: mundo, mapa_id: mapa_id }
      estado, resposta = send("#{acao}!", ctx, estado)
      resposta = { acao: acao, teste: nil, ganho: {}, minutos: 0, estado: nil, envenenado: nil }.merge(resposta)
      resposta[:resta] = resta(regra, estado)
      [bicho.merge('abate' => estado), resposta, primeira]
    end

    def exige_a_lamina!(sobrevivente)
      apis = Inventario.quantidades(sobrevivente).select { |_, n| n.positive? }.keys
      corta = Item.where(api_index: apis).any? { |item| item.props.is_a?(Hash) && item.props['corta'] == true }
      raise Recusa, 'sem lâmina para abater' unless corta
    end

    def novo_estado(bicho, regra, minuto)
      estacao = Mundo::Relogio.momento(minuto)[:estacao]
      { 'desde' => minuto, 'estacao' => estacao, 'carne_resta' => na_estacao(regra['carne'].to_i, bicho['especie'], estacao),
        'banha' => na_estacao(regra['banha'].to_i, bicho['especie'], estacao), 'feito' => [], 'teste_carnear' => nil }
    end

    # a carne e a banha pelo fator da estação (arredonda; mínimo 1 se a base é 1 ou mais)
    def na_estacao(base, especie, estacao)
      return 0 if base < 1

      fator = (NO_CORPO[especie] || NO_CORPO.fetch('padrao')).fetch(estacao)
      [(base * fator).round, 1].max
    end

    def resta(regra, estado)
      feito = estado['feito']
      { carne: estado['carne_resta'], pele: regra['pele'].present? && !feito.include?('esfolar'),
        trofeus: (regra['trofeus'].present? || estado['banha'].positive?) && !feito.include?('trofeu'),
        veneno: regra['veneno'] == true && !feito.include?('veneno') }
    end

    # os minutos de jogo do porte, meio a meio entre carnear e esfolar
    def minutos_do_porte(regra)
      CONFIG.fetch('minutos_por_porte').fetch(regra.fetch('porte'))
    end

    # ---- carnear: SAB (Sobrevivência) CD 10, UM teste por carcaça; a falha deixa METADE da carne
    def carnear!(ctx, estado)
      regra = ctx[:regra]
      raise Recusa, 'esta carcaça não tem carne' if regra['carne'].to_i.zero?

      teste = estado['teste_carnear']
      primeira_vez = teste.nil?
      if primeira_vez
        c = CONFIG.fetch('carnear')
        teste = rola(ctx, estado, 'carnear', atributo: c['atributo'], cd: c['cd'], proficiente: pericia?(ctx, c['pericia']))
                .merge(pericia: c['pericia'], ferramenta: nil)
        estado = estado.merge('teste_carnear' => teste.transform_keys(&:to_s),
                              'carne_resta' => teste[:sucesso] ? estado['carne_resta'] : estado['carne_resta'] / 2)
      end
      raise Recusa, 'já não resta carne na carcaça' if estado['carne_resta'].zero?

      leva = quanto_cabe(ctx[:sobrevivente], 'carne-crua', estado['carne_resta'])
      raise Recusa, 'não cabe mais nada na carga' if leva.zero?

      Inventario.adiciona!(ctx[:sobrevivente], { 'carne-crua' => leva }, minuto: ctx[:minuto])
      estado = estado.merge('carne_resta' => estado['carne_resta'] - leva)
      estado = estado.merge('feito' => (estado['feito'] + ['carnear']).uniq) if estado['carne_resta'].zero?
      metade = minutos_do_porte(regra) / 2
      [estado, { teste: primeira_vez ? teste.except(:rolagem_id, :chave, :natural) : nil, ganho: { 'carne-crua' => leva },
                 minutos: primeira_vez ? metade : 0 }]
    end

    # ---- esfolar: com Ferramentas de curtidor, DES + proficiência CD 12 (Sobrevivência: vantagem); sem, SAB (Sobrevivência)
    # com desvantagem. +5 = a pele inteira (`bom`); sucesso = inteira; falha = metade (`rasgado`); falha por 5 ou mais = nada
    def esfolar!(ctx, estado)
      regra = ctx[:regra]
      raise Recusa, 'esta carcaça não tem pele' if regra['pele'].blank?
      raise Recusa, 'a carcaça já foi esfolada' if estado['feito'].include?('esfolar')

      c = CONFIG.fetch('esfolar')
      sobrevivente = ctx[:sobrevivente]
      tem = TesteDeOficio.tem_ferramenta?(sobrevivente, c['ferramenta'])
      sobrevive = pericia?(ctx, c['pericia'])
      teste = if tem
                rola(ctx, estado, 'esfolar', atributo: c['atributo'], cd: c['cd'], proficiente: true,
                                             vantagem: sobrevive ? 'vantagem' : 'normal')
              else
                rola(ctx, estado, 'esfolar', atributo: 'wis', cd: c['cd'], proficiente: sobrevive, vantagem: 'desvantagem')
              end
      teste = teste.merge(pericia: c['pericia'], ferramenta: tem ? c['ferramenta'] : nil)
      margem = teste[:margem]
      pele = regra['pele']
      ganho, grau = if margem >= c['margem_bom'] then [pele, 'bom']
                    elsif teste[:sucesso] then [pele, 'inteiro']
                    elsif margem > -c['margem_nada'] then [pele.transform_values { |n| n / 2 }.select { |_, n| n.positive? }, 'rasgado']
                    else [{}, 'estragado']
                    end
      leva!(sobrevivente, ganho, ctx[:minuto])
      carnear = minutos_do_porte(regra) / 2
      [estado.merge('feito' => estado['feito'] + ['esfolar']),
       { teste: teste.except(:rolagem_id, :chave, :natural), ganho: ganho, estado: grau,
         minutos: minutos_do_porte(regra) - carnear }]
    end

    # ---- veneno: INT (Natureza) CD 20; o Kit de envenenador soma a proficiência, a Natureza dá vantagem. Sucesso = 1 glândula
    # e nada mais da cobra; falha por 5 ou mais = a mordida (CON CD 10, metade se salva)
    def veneno!(ctx, estado)
      raise Recusa, 'esta carcaça não tem veneno' unless ctx[:regra]['veneno'] == true
      raise Recusa, 'o veneno já foi tirado' if estado['feito'].include?('veneno')

      c = CONFIG.fetch('veneno')
      sobrevivente = ctx[:sobrevivente]
      tem = TesteDeOficio.tem_ferramenta?(sobrevivente, c['ferramenta'])
      teste = rola(ctx, estado, 'veneno', atributo: c['atributo'], cd: c['cd'], proficiente: tem,
                                          vantagem: pericia?(ctx, c['pericia']) ? 'vantagem' : 'normal')
             .merge(pericia: c['pericia'], ferramenta: tem ? c['ferramenta'] : nil)
      minutos = Dados::Rola.call(expressao: CONFIG.fetch('veneno_minutos'), chave: "#{chave(ctx, estado, 'veneno')}:minutos",
                                 fonte: :hmac, contexto: contexto(ctx, 'abate:veneno')).total
      ganho = {}
      envenenado = nil
      novo = estado.merge('feito' => estado['feito'] + ['veneno'])
      if teste[:sucesso]
        ganho = c.fetch('rende')
        leva!(sobrevivente, ganho, ctx[:minuto])
        novo = novo.merge('feito' => (novo['feito'] + ['esfolar']).uniq) # o resto da cobra se perde
      elsif teste[:margem] <= -c['margem_mordida']
        envenenado = morde!(ctx, estado, c['mordida'])
      end
      [novo, { teste: teste.except(:rolagem_id, :chave, :natural), ganho: ganho, minutos: minutos, envenenado: envenenado }]
    end

    # ---- troféu: sem teste; os `trofeus` e a banha (pela estação), uma vez
    def trofeu!(ctx, estado)
      regra = ctx[:regra]
      ganho = (regra['trofeus'] || {}).dup
      ganho['banha'] = estado['banha'] if estado['banha'].positive?
      raise Recusa, 'esta carcaça não tem troféu' if ganho.blank?
      raise Recusa, 'o troféu já foi tirado' if estado['feito'].include?('trofeu')

      leva!(ctx[:sobrevivente], ganho, ctx[:minuto])
      [estado.merge('feito' => estado['feito'] + ['trofeu'], 'banha' => 0), { ganho: ganho, minutos: 0 }]
    end

    def morde!(ctx, estado, mordida)
      sobrevivente = ctx[:sobrevivente]
      salva = rola(ctx, estado, 'mordida', atributo: mordida['salva'], cd: mordida['cd'], proficiente: false)
      bruto = Dados::Rola.call(expressao: mordida['dano'], chave: "#{chave(ctx, estado, 'mordida')}:dano", fonte: :hmac,
                               contexto: contexto(ctx, 'abate:mordida')).total
      dano = salva[:sucesso] ? [bruto / 2, 1].max : bruto
      Saude.sofre_dano!(sobrevivente, dano: dano, minuto: ctx[:minuto], mundo: ctx[:mundo])
      { dano: dano, salvou: salva[:sucesso], dados: salva[:dados], cd: salva[:cd] }
    end

    # ---- apoio
    def pericia?(ctx, pericia)
      pericia.present? && ctx[:sobrevivente].proficiente?(pericia)
    end

    def chave(ctx, estado, acao)
      "abate:#{ctx[:bicho]['id']}:min-#{estado['desde']}:#{acao}:sob-#{ctx[:sobrevivente].id}"
    end

    def contexto(ctx, causa)
      { 'mundo_id' => ctx[:mundo].id, 'sobrevivente_id' => ctx[:sobrevivente].id, 'mapa_id' => ctx[:mapa_id],
        'objeto_id' => ctx[:bicho]['id'], 'causa' => causa, 'minuto' => ctx[:minuto] }
    end

    def rola(ctx, estado, acao, atributo:, cd:, proficiente:, vantagem: 'normal')
      TesteDeOficio.rola(ctx[:sobrevivente], chave: chave(ctx, estado, acao), contexto: contexto(ctx, "abate:#{acao}"),
                                             atributo: atributo, cd: cd, proficiente: proficiente, vantagem: vantagem)
    end

    # o maior n (até `quer`) de `api` que cabe na carga
    def quanto_cabe(sobrevivente, api, quer)
      quer.downto(1).find { |n| cabe?(sobrevivente, Inventario.peso_g({ api => n })) } || 0
    end

    def cabe?(sobrevivente, mais_g)
      Coleta.cabe?(peso_g: sobrevivente.peso_g, mais_g: mais_g, forca: sobrevivente.atributos.fetch('str'),
                   bonus_g: Companheiro.bonus_g(sobrevivente))
    end

    # leva TUDO ou recusa (a pele e o troféu não se partem): o que não cabe fica na carcaça
    def leva!(sobrevivente, ganho, minuto)
      return if ganho.blank?

      raise Recusa, 'acima da carga' unless cabe?(sobrevivente, Inventario.peso_g(ganho))

      Inventario.adiciona!(sobrevivente, ganho, minuto: minuto)
    end
  end
end
