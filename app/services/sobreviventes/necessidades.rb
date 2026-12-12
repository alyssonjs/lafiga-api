# frozen_string_literal: true

module Sobreviventes
  # AS NECESSIDADES e A EXAUSTÃO (L1.11; `sobrevivencia.md` §4.2–§4.6, §4.15, §5 e §7; RC-11, RC-15, RC-16; DD-02,
  # DD-09, DD-11): a fome, a sede, o sono, o descanso longo, o frio e a exaustão como régua única.
  #
  # Só REGRAS PURAS: inteiros, nada de relógio nem de sorteio (plano D11). O dado vem de fora: quem precisa de um teste
  # recebe o resultado (`sucesso`) ou chama o `rola` que lhe passaram (na agenda, o `Dados::Teste` com a fonte `hmac`;
  # nos casos, o natural fixo). As horas reais entram em MILISSEGUNDOS inteiros (`Mundo::Relogio.ms`), para o front
  # fazer a mesma conta. Devolvem Hash com chaves em texto e passam pelos mesmos casos do front
  # (`config/mundo/sobrevivencia_casos.json`, `front-lafiga/src/jogo/regras/necessidades.ts`).
  #
  # Quem grava: a virada do dia (`Mundo::Agenda::ViradaDoDia`), a hora gelada (`Mundo::Agenda::HoraGelada`) e as ações
  # do jogador (`Api::V1::Player::GroupNecessidadesController`).
  module Necessidades
    module_function

    # RC-15 (DD-09): −2 em todo teste de d20 e −1,5 m (5 pés) de deslocamento por nível; o nível 6 mata
    EXAUSTAO_MAXIMA = Sobrevivente::EXAUSTAO_MAXIMA
    PENALIDADE_POR_NIVEL = 2
    DESLOCAMENTO_FT_POR_NIVEL = 5
    # a fome (PHB; RC-12): 0,5 kg por dia; 3 + mod. de CON dias sem comer (mínimo 1), contados em meios-dias
    RACAO_G = 500
    MEIA_RACAO_G = 250
    DIAS_SEM_COMER_BASE = 3
    # a sede (PHB; RC-12): 3 L por dia; metade → CON CD 15; menos que metade → +1 sem teste; já exausto → +2
    AGUA_ML = 3000
    MEIA_AGUA_ML = 1500
    CD_SEDE = 15
    # o frio extremo (DMG): na faixa GELADA, CON CD 10 a cada hora de jogo
    CD_FRIO = 10
    # o sono (Xanathar's): 24 h sem fechar um descanso longo → CON CD 10, +5 por período seguido
    CD_SONO = 10
    CD_SONO_POR_PERIODO = 5
    HORAS_SEM_DESCANSO = 24
    HORAS_NO_DIA = 24
    # o descanso longo: 8 h de jogo
    DESCANSO_LONGO_MIN = 480
    # a virada do dia às 4h (§4.15)
    MINUTOS_NO_DIA = Mundo::Relogio::MINUTOS_NO_DIA
    MINUTO_DA_VIRADA = 4 * 60
    # O ONLINE (§7): um batimento vale este tanto de segundos reais (a mesma janela do `Saude::JANELA_ONLINE_S`); ao
    # voltar depois de sumir, 5 min reais sem cobrança (`protecao_ao_voltar`, §6)
    ONLINE_S = 120
    PROTECAO_AO_VOLTAR_S = 300
    # as faixas térmicas (RC-08), da mais quente à mais fria; a correção +1 sobe uma faixa (esquenta)
    FAIXAS = %w[quente amena fresca fria gelada].freeze
    GELADA = 'gelada'
    # a resistência da raça que dá vantagem no teste do frio (RC-16), como o `Sobreviventes::Raca` a grava
    RESISTENCIA_AO_FRIO = 'frio'
    # A COMIDA do catálogo sem campo de gramas (`items.props` não tem): a ração de um dia (o PHB, "Rations (1 day)") vale
    # a ração inteira do jogo, 500 g de comida (RC-12), qualquer que seja o peso do item. Um item novo diz a comida pelo
    # `props['comida_g']` (a fruta e a raiz do forrageio, L1.12) e a água pelo `props['agua_ml']`.
    COMIDA_DO_CATALOGO_G = { 'racao' => RACAO_G, 'racoes' => RACAO_G, 'racao-de-viagem' => RACAO_G }.freeze

    # ───────────────────────────── a exaustão ─────────────────────────────

    def prende_exaustao(nivel)
      nivel.to_i.clamp(0, EXAUSTAO_MAXIMA)
    end

    # O que a exaustão tira de todo d20 (um número ≤ 0).
    def penalidade_d20(exaustao)
      -PENALIDADE_POR_NIVEL * exaustao.to_i
    end

    def deslocamento_ft(base_ft, exaustao)
      [base_ft.to_i - (DESLOCAMENTO_FT_POR_NIVEL * exaustao.to_i), 0].max
    end

    # Uma salvaguarda de CON com o dado dado (os casos; o front prevê): o natural mantido (o maior na vantagem, o menor na
    # desvantagem) + o modificador + a penalidade da exaustão, contra a CD. A mesma conta do `Dados::Teste`.
    def salvaguarda(naturais:, mod:, exaustao:, cd:, vantagem: 'normal')
      naturais = Array(naturais)
      natural = case vantagem.to_s
                when 'vantagem' then naturais.max
                when 'desvantagem' then naturais.min
                else naturais.first
                end
      total = natural + mod + penalidade_d20(exaustao)
      { 'natural' => natural, 'total' => total, 'sucesso' => total >= cd }
    end

    # ───────────────────────────── a fome (§4.3) ─────────────────────────────

    # `2 × max(1, 3 + mod_CON)` meios-dias.
    def limite_da_fome(con)
      2 * [1, DIAS_SEM_COMER_BASE + Sobrevivente.modificador(con)].max
    end

    # A comida na virada: a ração inteira zera; a meia (≥ 250 g) soma 1; menos que a meia conta como nenhuma e soma 2.
    # Passou do limite: +1 exaustão. Sem cobrar (o offline, a proteção, §7), a fome anda até o limite e PARA (não passa
    # do limite nem do que já era).
    def comida(meios_dias:, comida_g:, con:, cobra: true)
      limite = limite_da_fome(con)
      novo = if comida_g >= RACAO_G then 0
             elsif comida_g >= MEIA_RACAO_G then meios_dias + 1
             else meios_dias + 2
             end
      novo = [novo, [limite, meios_dias].max].min unless cobra
      { 'meios_dias' => novo, 'limite' => limite, 'exaustao' => cobra && novo > limite ? 1 : 0 }
    end

    # ───────────────────────────── a sede (§4.4) ─────────────────────────────

    # `nada` (≥ 3 L), `teste` (1,5–2,999 L: CON CD 15) ou `sem_teste` (< 1,5 L).
    def sede_pede(agua_ml)
      return 'nada' if agua_ml >= AGUA_ML
      return 'teste' if agua_ml >= MEIA_AGUA_ML

      'sem_teste'
    end

    # A sede na virada: o que pede e quanto cobra; já exausto, +2 em vez de +1. `sucesso` é o do teste (só quando pede).
    def sede(agua_ml:, exaustao:, sucesso: nil, cobra: true)
      pede = cobra ? sede_pede(agua_ml) : 'nada'
      nivel = exaustao.positive? ? 2 : 1
      delta = case pede
              when 'teste' then sucesso ? 0 : nivel
              when 'sem_teste' then nivel
              else 0
              end
      { 'pede' => pede, 'cd' => pede == 'teste' ? CD_SEDE : nil, 'exaustao' => delta }
    end

    # ───────────────────────────── o sono (§4.6) ─────────────────────────────

    def cd_do_sono(periodos)
      CD_SONO + (CD_SONO_POR_PERIODO * periodos)
    end

    # As horas vividas que a virada soma: o dia inteiro só para quem a virada cobra e já viveu uma virada antes (a
    # primeira do sobrevivente não soma: ele chegou no meio do dia, e a primeira cobrança só vem depois de 24 h vividas).
    def horas_da_virada(cobra:, primeira:)
      cobra && !primeira ? HORAS_NO_DIA : 0
    end

    # O sono na virada: soma as horas; com 24 ou mais (e cobrando), o teste de CON contra 10 + 5 × períodos seguidos; na
    # falha, +1 exaustão. Passe ou falhe, o período conta: as horas descem 24 e os períodos sobem 1. `sucesso` é o do
    # teste (só quando pede).
    def sono(horas:, periodos:, soma: 0, cobra: true, sucesso: nil)
      horas += soma
      unless cobra && horas >= HORAS_SEM_DESCANSO
        return { 'pede' => false, 'cd' => nil, 'horas' => horas, 'periodos' => periodos, 'exaustao' => 0 }
      end

      { 'pede' => true, 'cd' => cd_do_sono(periodos), 'horas' => horas - HORAS_SEM_DESCANSO,
        'periodos' => periodos + 1, 'exaustao' => sucesso ? 0 : 1 }
    end

    # ───────────────────────────── o descanso longo (§4.2, §4.6) ─────────────────────────────

    # O descanso fecha quando as 8 h de jogo passam desde o deitar.
    def descanso_fechou?(deitado_em:, minuto:)
      !deitado_em.nil? && minuto - deitado_em >= DESCANSO_LONGO_MIN
    end

    # A dose inteira do dia (o SRD: a exaustão da fome ou da sede só sai com a dose cheia).
    def dose_inteira?(comida_g:, agua_ml:)
      comida_g >= RACAO_G && agua_ml >= AGUA_ML
    end

    # O descanso que fechou: tira 1 nível só com a dose inteira no dia; zera o contador do sono. Os PV e os dados de vida
    # são do contrato do L1.14 (`Saude.recupera_no_descanso_longo`).
    def descanso(exaustao:, dose_inteira:)
      { 'exaustao' => dose_inteira ? prende_exaustao(exaustao - 1) : exaustao, 'horas' => 0, 'periodos' => 0 }
    end

    # ───────────────────────────── o frio (§4.5) ─────────────────────────────

    # A faixa com a correção somada (+1 esquenta, −1 esfria), presa entre QUENTE e GELADA.
    def faixa(base, correcao = 0)
      indice = FAIXAS.index(base.to_s)
      raise ArgumentError, "faixa desconhecida: #{base.inspect}" unless indice

      FAIXAS[(indice - correcao).clamp(0, FAIXAS.size - 1)]
    end

    # A faixa de quem está nela: o molhado −1 (o resto das correções, a fogueira e o abrigo, é o L1.13; o clima, o L1.9).
    def faixa_do_sobrevivente(base:, molhado:)
      faixa(base, molhado ? -1 : 0)
    end

    def molhado?(molhado_ate:, minuto:)
      !molhado_ate.nil? && molhado_ate > minuto
    end

    # RC-16: a resistência a frio dá VANTAGEM no teste, não o passe.
    def vantagem_contra_o_frio(resistencias)
      Array(resistencias).include?(RESISTENCIA_AO_FRIO) ? 'vantagem' : 'normal'
    end

    # A hora em GELADA: CON CD 10 ou +1 exaustão; fora da GELADA (ou sem cobrar) nada.
    def frio(faixa:, sucesso: nil, cobra: true)
      pede = cobra && faixa == GELADA
      { 'pede' => pede, 'cd' => pede ? CD_FRIO : nil, 'exaustao' => pede && !sucesso ? 1 : 0 }
    end

    # ───────────────────────────── o online (§7) ─────────────────────────────

    # Online = o último batimento cabe na janela antes do agora.
    def online?(batimento_ms:, agora_ms:)
      !batimento_ms.nil? && batimento_ms <= agora_ms && agora_ms - batimento_ms <= ONLINE_S * 1000
    end

    def protegido?(protegido_ms:, agora_ms:)
      !protegido_ms.nil? && agora_ms <= protegido_ms
    end

    # A regra só cobra quem está online e fora da proteção (RC-11).
    def cobra?(batimento_ms:, protegido_ms:, agora_ms:)
      online?(batimento_ms: batimento_ms, agora_ms: agora_ms) && !protegido?(protegido_ms: protegido_ms, agora_ms: agora_ms)
    end

    # O batimento de quem estava sumido (nunca bateu, ou o último já saiu da janela) é uma VOLTA: abre a proteção.
    def batimento(anterior_ms:, protegido_ms:, agora_ms:)
      voltou = !online?(batimento_ms: anterior_ms, agora_ms: agora_ms)
      protegido = voltou ? agora_ms + (PROTECAO_AO_VOLTAR_S * 1000) : protegido_ms
      { 'voltou' => voltou, 'batimento_ms' => agora_ms, 'protegido_ms' => protegido }
    end

    # ───────────────────────────── a virada do dia (§4.15) ─────────────────────────────

    # O minuto da próxima virada (4h) estritamente depois de `minuto`.
    def proxima_virada(minuto)
      dia, do_dia = minuto.divmod(MINUTOS_NO_DIA)
      dia += 1 if do_dia >= MINUTO_DA_VIRADA
      (dia * MINUTOS_NO_DIA) + MINUTO_DA_VIRADA
    end

    # A VIRADA de UM sobrevivente, na ordem do §4.15: 1. a comida; 2. a água; 3. o sono; 4. o descanso que fechou; 5. a
    # morte por exaustão 6 (o 6. o retorno é do L1.14). Cada passo vê a exaustão que o anterior deixou (o "já exausto" da
    # sede e o −2 por nível nos testes).
    #
    # `estado`: `con`, `exaustao`, `meios_dias`, `comida_g`, `agua_ml`, `horas`, `periodos`, `deitado_em` e, se o
    # descanso atravessou uma virada anterior, `dose_do_descanso` (a dose daquele dia, gravada nela). `cobra`: online e
    # fora da proteção. `primeira`: a primeira virada do sobrevivente. `rola`: `->(tipo, cd:, exaustao:)` → Hash com
    # `sucesso` (e o que mais o feed quiser: o natural, o total, a rolagem). `tipo`: `sede` ou `sono`.
    #
    # Devolve `estado` (o novo, com a comida e a água do dia zeradas), `passos` (o feed da virada), `dose_inteira` (a
    # dose deste dia, para um descanso que ainda não fechou), `descansou` e `morre`.
    def vira(estado, cobra:, primeira:, minuto:, rola:)
      e = estado.transform_keys(&:to_s)
      exaustao = e['exaustao']
      passos = []

      fome = comida(meios_dias: e['meios_dias'], comida_g: e['comida_g'], con: e['con'], cobra: cobra)
      exaustao = prende_exaustao(exaustao + fome['exaustao'])
      passos << fome.merge('passo' => 'comida', 'comida_g' => e['comida_g'])

      teste = sede_pede(e['agua_ml']) == 'teste' && cobra ? rola.call('sede', cd: CD_SEDE, exaustao: exaustao) : nil
      agua = sede(agua_ml: e['agua_ml'], exaustao: exaustao, sucesso: teste && teste['sucesso'], cobra: cobra)
      exaustao = prende_exaustao(exaustao + agua['exaustao'])
      passos << agua.merge('passo' => 'agua', 'agua_ml' => e['agua_ml'], 'teste' => teste)

      fechou = descanso_fechou?(deitado_em: e['deitado_em'], minuto: minuto)
      horas = e['horas']
      periodos = e['periodos']
      if fechou
        passos << { 'passo' => 'sono', 'pede' => false, 'pulado' => 'descansou', 'exaustao' => 0 }
      else
        previa = sono(horas: horas, periodos: periodos, soma: horas_da_virada(cobra: cobra, primeira: primeira), cobra: cobra)
        teste = previa['pede'] ? rola.call('sono', cd: previa['cd'], exaustao: exaustao) : nil
        dormiu = sono(horas: horas, periodos: periodos, soma: horas_da_virada(cobra: cobra, primeira: primeira),
                      cobra: cobra, sucesso: teste && teste['sucesso'])
        horas = dormiu['horas']
        periodos = dormiu['periodos']
        exaustao = prende_exaustao(exaustao + dormiu['exaustao'])
        passos << dormiu.merge('passo' => 'sono', 'teste' => teste)
      end

      dose_hoje = dose_inteira?(comida_g: e['comida_g'], agua_ml: e['agua_ml'])
      deitado_em = e['deitado_em']
      if fechou
        dose = e['dose_do_descanso'].nil? ? dose_hoje : e['dose_do_descanso']
        antes = exaustao
        fim = descanso(exaustao: exaustao, dose_inteira: dose)
        exaustao = fim['exaustao']
        horas = fim['horas']
        periodos = fim['periodos']
        deitado_em = nil
        passos << { 'passo' => 'descanso', 'dose_inteira' => dose, 'exaustao' => exaustao - antes }
      end

      morre = exaustao >= EXAUSTAO_MAXIMA
      passos << { 'passo' => 'morte', 'exaustao' => exaustao } if morre

      {
        'estado' => e.merge('exaustao' => exaustao, 'meios_dias' => fome['meios_dias'], 'comida_g' => 0, 'agua_ml' => 0,
                            'horas' => horas, 'periodos' => periodos, 'deitado_em' => deitado_em),
        'passos' => passos, 'dose_inteira' => dose_hoje, 'descansou' => fechou, 'morre' => morre,
      }
    end

    # ───────────────────────────── a leitura ─────────────────────────────

    # O deslocamento da raça quando o traço falta (o humano do SRD).
    DESLOCAMENTO_BASE_FT = 30

    # O que o HUD lê (L1.11, sem tela ainda): a exaustão e o que ela tira, a fome, a sede, o sono, o descanso e a
    # próxima virada. Só lê o sobrevivente; o minuto de jogo e a hora real (ms) vêm de quem chama (plano D11).
    def para_api(sobrevivente, minuto:, agora_ms:)
      s = sobrevivente
      protegido_ms = s.protegido_ate && Mundo::Relogio.ms(s.protegido_ate)
      {
        sobrevivente_id: s.id,
        exaustao: s.exaustao,
        exaustao_maxima: EXAUSTAO_MAXIMA,
        penalidade_d20: penalidade_d20(s.exaustao),
        deslocamento_ft: deslocamento_ft(s.tracos['deslocamento_ft'] || DESLOCAMENTO_BASE_FT, s.exaustao),
        fome: {
          meios_dias_sem_comer: s.meios_dias_sem_comer, limite: limite_da_fome(s.atributos['con']),
          comida_g_hoje: s.comida_g_hoje, racao_g: RACAO_G, meia_racao_g: MEIA_RACAO_G,
        },
        sede: { agua_ml_hoje: s.agua_ml_hoje, agua_ml: AGUA_ML, meia_agua_ml: MEIA_AGUA_ML, pede: sede_pede(s.agua_ml_hoje) },
        sono: {
          horas_vividas_sem_descanso: s.horas_vividas_sem_descanso, periodos_seguidos: s.periodos_seguidos,
          cd: cd_do_sono(s.periodos_seguidos),
        },
        descanso: {
          deitado: !s.deitado_em.nil?, deitado_em: s.deitado_em,
          fecha_em: s.deitado_em && (s.deitado_em + DESCANSO_LONGO_MIN),
          dose_inteira: dose_inteira?(comida_g: s.comida_g_hoje, agua_ml: s.agua_ml_hoje),
        },
        molhado: molhado?(molhado_ate: s.molhado_ate, minuto: minuto),
        proxima_virada: proxima_virada(minuto),
        protegido: protegido?(protegido_ms: protegido_ms, agora_ms: agora_ms),
        protegido_ate: s.protegido_ate,
        batimento_em: s.batimento_em,
      }
    end

    # ───────────────────────────── os itens ─────────────────────────────

    # Os gramas de comida de UMA unidade do item (0 = não é comida).
    def comida_do_item_g(api_index:, props:)
      g = (props || {})['comida_g']
      return g if g.is_a?(Integer) && g.positive?

      COMIDA_DO_CATALOGO_G.fetch(api_index.to_s, 0)
    end

    # Os mL de água de UMA unidade do item (0 = não se bebe).
    def agua_do_item_ml(props:)
      ml = (props || {})['agua_ml']
      ml.is_a?(Integer) && ml.positive? ? ml : 0
    end
  end
end
