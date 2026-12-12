# frozen_string_literal: true

module Sobreviventes
  # O servidor guarda somente o progresso; o roteiro e as falas moram no cliente.
  module Tutorial
    module_function

    class Recusa < StandardError; end

    CHAVES = %w[modo tom feitos conquistas aberto fechado_minuto pulou_em aceitas contadores].freeze
    PROVAS = {
      'Q-SEC-01' => { entrega: { 'carne-assada' => 4 }, recompensa: { 'corda-de-fibra' => 2 } },
      'Q-SEC-04' => { entrega: { 'couro' => 4 }, contadores: { 'esfolou_cervo' => 2 }, recompensa: { 'corda-de-fibra' => 2 } },
      'Q-SEC-09' => { contadores: { 'abateu_cervo_lanca' => 1, 'recolheu_lanca' => 1 }, recompensa: { 'couro' => 2 } },
      'Q-SEC-10' => { entrega: { 'pele-de-lobo' => 1 }, contadores: { 'abateu_lobo' => 1, 'esfolou_lobo' => 1 }, recompensa: { 'presa-de-lobo' => 2 } },
      'Q-SEC-05' => { entrega: { 'pedra' => 10 }, recompensa: { 'picareta-de-pedra' => 1 } },
      'Q-ANT-FOR-01' => { entrega: { 'fruta' => 6 }, recompensa: { 'cantil-de-casca-cheio' => 1 } }
    }.freeze
    # O ARCO PRINCIPAL (DD-188): o capítulo seguinte abre quando o anterior fecha (`fecha`) e, se tem `abre`, a partir do minuto
    # de jogo gravado nessa chave (o amanhecer seguinte). Espelho de `front-lafiga/src/jogo/roteiros/capitulos.ts`.
    # As provas da Vau (`provas-da-vau`) são SECUNDÁRIAS: abrem no P15 e seguem em paralelo, sem travar o arco.
    ARCO = [
      { id: 'primeira-noite', fecha: 'P15-machado', versao: 2 },
      { id: 'a-trilha', fecha: 'T06-noite', abre: 'trilha_abre_minuto', versao: 1 },
      { id: 'a-defesa', fecha: 'D06-defesa', abre: 'defesa_abre_minuto', versao: 1 },
      { id: 'o-caminho', fecha: 'C03-prova', abre: 'caminho_abre_minuto', versao: 1 },
      # a vila que cresce (dias 7–10, R9): a Lia e o varal, a horta e a casa, o ferro, a torre e a ronda (fecha o tutorial longo)
      { id: 'a-semente', fecha: 'S03-varal', abre: 'semente_abre_minuto', versao: 1 },
      { id: 'a-horta', fecha: 'H02-casa', abre: 'horta_abre_minuto', versao: 1 },
      { id: 'o-ferro', fecha: 'F03-carvao', abre: 'ferro_abre_minuto', versao: 1 },
      { id: 'a-torre', fecha: 'R05-ronda', abre: 'torre_abre_minuto', versao: 1 }
    ].freeze
    PASSOS_DA_TRILHA = %w[T01-trilha T02-marcos T03-vila T04-matilha T05-portas T06-noite].freeze
    # a defesa (dias 4–5, R9b): a paliçada, as tochas e a primeira defesa
    PASSOS_DA_DEFESA = %w[D01-estacas D02-palicada D03-tochas D04-vau D05-anel D06-defesa].freeze
    # o caminho e a arma (dia 6, R6): a classe, a arma da classe na bancada da vila e a prova contra o lobo solitário
    PASSOS_DO_CAMINHO = %w[C01-classe C02-arma C03-prova].freeze
    # a vila que cresce (dias 7–10, R9): um capítulo por dia
    PASSOS_DA_SEMENTE = %w[S01-moinho S02-comida S03-varal].freeze
    PASSOS_DA_HORTA = %w[H01-canteiros H02-casa].freeze
    PASSOS_DO_FERRO = %w[F01-forja F02-veio F03-carvao].freeze
    PASSOS_DA_TORRE = %w[R01-muralha R02-torre R03-andarilhos R04-acolher R05-ronda].freeze
    # os passos principais do arco que pagam XP (o P15 e os de antes têm o XP deles em outro lugar)
    PASSOS_COM_XP = (PASSOS_DA_TRILHA + PASSOS_DA_DEFESA + PASSOS_DO_CAMINHO + PASSOS_DA_SEMENTE + PASSOS_DA_HORTA +
                     PASSOS_DO_FERRO + PASSOS_DA_TORRE).freeze
    XP_DO_PASSO_DA_TRILHA = 12
    MINUTOS_NO_DIA = Mundo::Relogio::MINUTOS_NO_DIA
    HORA_DO_AMANHECER = 360
    MODOS = %w[completo curto pulado].freeze
    TONS = %w[humilde confiante calado].freeze

    # O minuto de jogo do PRÓXIMO amanhecer (6h) depois de `minuto`.
    def proximo_amanhecer(minuto)
      dia, do_dia = minuto.divmod(MINUTOS_NO_DIA)
      ((do_dia < HORA_DO_AMANHECER ? dia : dia + 1) * MINUTOS_NO_DIA) + HORA_DO_AMANHECER
    end

    def minuto_do_mundo(sobrevivente, agora)
      sobrevivente.vila&.mundo&.minuto_em(agora)
    end

    # O capítulo principal de agora: o último do arco cujo anterior fechou e cuja hora de abrir já chegou (sem mundo, não abre).
    def capitulo_principal(progresso, minuto)
      atual = ARCO.first
      ARCO.each_cons(2) do |anterior, proximo|
        break unless progresso['feitos'].include?(anterior[:fecha])

        abre = proximo[:abre] && progresso[proximo[:abre]]
        break if proximo[:abre] && (!abre.is_a?(Integer) || minuto.nil? || minuto < abre)

        atual = proximo
      end
      atual
    end

    # A marca de abertura de cada capítulo do arco nasce quando o passo que fecha o anterior entra em `feitos` (o amanhecer seguinte).
    def marca_aberturas(progresso, minuto)
      ARCO.each_cons(2) do |anterior, proximo|
        chave = proximo[:abre]
        next unless chave && progresso['feitos'].include?(anterior[:fecha])

        progresso[chave] = proximo_amanhecer(minuto) if !progresso[chave].is_a?(Integer) && minuto
      end
    end

    # A ordem fixa (roteiro/versao/aberto/capitulos) que o cliente lê; `trilha_abre_minuto` nasce quando o P15 entra em `feitos`
    # `defesa_abre_minuto` quando o T06 entra, `caminho_abre_minuto` quando o D06 entra e, nos dias 7–10, `semente_/horta_/ferro_/torre_abre_minuto`
    # quando o C03, o S03, o H02 e o F03 entram.
    def deriva(progresso, minuto)
      marca_aberturas(progresso, minuto)
      capitulo = capitulo_principal(progresso, minuto)
      progresso['roteiro'] = capitulo[:id]
      progresso['versao'] = capitulo[:versao]
      if progresso['feitos'].include?('P15-machado')
        aberto = progresso['aberto'].to_s
        progresso['aberto'] = nil unless aberto.start_with?('Q-') || PASSOS_COM_XP.include?(aberto)
      end
      progresso['aberto'] = nil if progresso['entregues'].include?(progresso['aberto'])
      progresso['capitulos'] = { 'primeira-noite' => progresso['feitos'].grep(/\A(?:P|L)\d/),
                                 'a-trilha' => progresso['feitos'].grep(/\AT\d/),
                                 'a-defesa' => progresso['feitos'].grep(/\AD\d/),
                                 'o-caminho' => progresso['feitos'].grep(/\AC\d/),
                                 'a-semente' => progresso['feitos'].grep(/\AS\d/),
                                 'a-horta' => progresso['feitos'].grep(/\AH\d/),
                                 'o-ferro' => progresso['feitos'].grep(/\AF\d/),
                                 'a-torre' => progresso['feitos'].grep(/\AR\d/),
                                 'provas-da-vau' => progresso['entregues'] }
      progresso
    end

    def para_api(sobrevivente, agora: Time.current)
      progresso = padrao(sobrevivente).merge(sobrevivente.tutorial || {})
      deriva(progresso, minuto_do_mundo(sobrevivente, agora))
    end

    def atualiza!(sobrevivente, entrada, agora: Time.current)
      raise Recusa, 'tutorial deve ser um objeto' unless entrada.is_a?(Hash)

      dados = entrada.stringify_keys
      raise Recusa, 'campo desconhecido no tutorial' if (dados.keys - CHAVES).any?
      raise Recusa, 'modo inválido' if dados.key?('modo') && !MODOS.include?(dados['modo'])
      raise Recusa, 'tom inválido' if dados.key?('tom') && !dados['tom'].nil? && !TONS.include?(dados['tom'])
      %w[feitos conquistas aceitas].each do |nome|
        next unless dados.key?(nome)

        lista = dados[nome]
        raise Recusa, "#{nome} deve ser uma lista de até 100 ids de 60 letras" unless lista.is_a?(Array) &&
          lista.size <= 100 && lista.all? { |id| id.is_a?(String) && id.present? && id.length <= 60 }
      end
      if dados.key?('contadores')
        raise Recusa, 'contadores inválidos' unless dados['contadores'].is_a?(Hash) && dados['contadores'].size <= 20 &&
          dados['contadores'].all? { |id, n| id.is_a?(String) && id.match?(/\A[a-z_]{1,40}\z/) && n.is_a?(Integer) && n.between?(0, 1000) }
      end
      if dados.key?('aberto') && !dados['aberto'].nil? && (!dados['aberto'].is_a?(String) || dados['aberto'].length > 60)
        raise Recusa, 'passo aberto inválido'
      end
      %w[fechado_minuto pulou_em].each do |nome|
        next unless dados.key?(nome)
        raise Recusa, "#{nome} deve ser um minuto de jogo" unless dados[nome].nil? ||
          (dados[nome].is_a?(Integer) && dados[nome] >= 0)
      end

      sobrevivente.with_lock do
        atual = para_api(sobrevivente, agora: agora)
        %w[feitos conquistas aceitas].each do |nome|
          dados[nome] = (atual[nome] + dados[nome]).uniq if dados.key?(nome)
          raise Recusa, "#{nome} passou de 100 ids" if dados[nome]&.size.to_i > 100
        end
        if dados.key?('contadores')
          dados['contadores'] = atual['contadores'].merge(dados['contadores']) { |_, antigo, novo| [antigo, novo].max }
        end
        novo = atual.merge(dados)
        # +12 XP, uma vez, por passo principal do arco (da trilha à torre) que entra em `feitos` (o cliente manda os feitos; o servidor soma)
        fechados = (PASSOS_COM_XP & novo['feitos']) - (PASSOS_COM_XP & atual['feitos'])
        novo['xp'] = atual['xp'].to_i + (fechados.size * XP_DO_PASSO_DA_TRILHA) if fechados.any?
        deriva(novo, minuto_do_mundo(sobrevivente, agora))
        novo['chegada_ms'] ||= Mundo::Relogio.ms(agora)
        sobrevivente.update!(tutorial: novo)
        novo
      end
    end

    # A tabela de custo é do servidor. A trava cobre a conferência, a retirada, a recompensa e a marca: repetir não paga.
    def entrega!(sobrevivente, quest)
      regra = PROVAS[quest]
      raise Recusa, 'quest desconhecida' unless regra

      sobrevivente.with_lock do
        atual = para_api(sobrevivente)
        unless atual['feitos'].include?('P15-machado')
          raise Recusa, 'termine a primeira noite antes das provas'
        end
        indice = PROVAS.keys.index(quest)
        anteriores = PROVAS.keys.take(indice).reject { |id| id == 'Q-ANT-FOR-01' }
        raise Recusa, 'termine a prova anterior' unless (anteriores - atual['entregues']).empty?
        if quest == 'Q-ANT-FOR-01' && sobrevivente.antecedente != 'outlander'
          raise Recusa, 'prova do Forasteiro'
        end
        return { tutorial: atual, inventario: Inventario.para_api(sobrevivente) } if atual['entregues'].include?(quest)
        raise Recusa, 'aceite a prova com a Vau primeiro' unless atual['aceitas'].include?(quest)

        (regra[:contadores] || {}).each do |nome, total|
          raise Recusa, "falta #{nome}" if atual['contadores'][nome].to_i < total
        end
        entrada = regra[:entrega] || {}
        entrada.each do |api, total|
          raise Recusa, "falta #{api}" if Inventario.quantidades(sobrevivente)[api].to_i < total
        end
        # As quests sem item dependem dos contadores persistidos pelo cliente nesta etapa provisória.
        Inventario.tira!(sobrevivente, entrada) if entrada.any?
        Inventario.adiciona!(sobrevivente, regra.fetch(:recompensa))
        novo = atual.merge('entregues' => atual['entregues'] + [quest], 'xp' => atual['xp'] + 12, 'aberto' => nil)
        novo['capitulos'] = novo['capitulos'].merge('provas-da-vau' => novo['entregues'])
        sobrevivente.update!(tutorial: novo)
        { tutorial: novo, inventario: Inventario.para_api(sobrevivente) }
      end
    end

    def padrao(sobrevivente)
      { 'roteiro' => 'primeira-noite', 'versao' => 2, 'modo' => 'completo', 'tom' => nil,
        'feitos' => [], 'conquistas' => [], 'aceitas' => [], 'entregues' => [], 'contadores' => {}, 'xp' => 0,
        'aberto' => nil, 'chegada_ms' => nil,
        'fechado_minuto' => nil, 'pulou_em' => nil }
    end
  end
end
