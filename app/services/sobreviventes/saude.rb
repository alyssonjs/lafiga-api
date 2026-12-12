# frozen_string_literal: true

module Sobreviventes
  # A SAÚDE do sobrevivente (L1.14, `sobrevivencia.md` §4.7 e §4.8; o PHB cap. 9): o PV, os dados de vida, o cair, os
  # testes contra a morte, estabilizar, a cura, a morte, a volta e o corpo.
  #
  # ⚠️ O CONTRATO com o L1.11 (a virada do dia, §4.15): `recupera_no_descanso_longo` (o passo 4) e `morre!` (o passo 5)
  # guardam a assinatura e o comportamento. A morte que também marca a volta e deixa o corpo é `morre_e_marca_a_volta!`,
  # que chama o `morre!`.
  #
  # Duas camadas:
  #   - as REGRAS PURAS (`teste_contra_a_morte`, `dano`, `cura`, `volta`, `descanso_curto`, `minutos_de_jogo`,
  #     `minutos_online`, `total_da_medicina`): só inteiros, devolvem um Hash com chaves em texto e passam pelos mesmos
  #     casos do front (`config/mundo/saude_casos.json`, `front-lafiga/src/jogo/regras/saude.ts`);
  #   - as que GRAVAM (com `!`): aplicam as regras ao sobrevivente e marcam os eventos na agenda (`contra_a_morte`,
  #     `retorno`). Quem chama passa o "agora": o minuto de jogo e, quando precisa, a hora real (plano D11: nada de
  #     relógio da máquina nem sorteio aqui; os dados são do `Dados::Teste`/`Dados::Rola` com a fonte `hmac`).
  #
  # Os estados (§7): de pé (PV > 0) → caído (0 PV, `caido_em`; os testes correndo) ↔ estabilizado (`estabilizado_em`) →
  # morto (0 PV, `morto_em`, sem `caido_em`) → de pé de novo na volta. O `morto_em` FICA depois da volta enquanto houver
  # corpo com itens: é a âncora do corpo. Morto é `morto?`, nunca só `morto_em` presente.
  module Saude
    module_function

    # Uma recusa da regra (o 422 no controller): a mensagem vai para o jogador.
    class Recusa < StandardError; end

    CD_CONTRA_A_MORTE = 10
    CD_MEDICINA = 10
    # 3 sucessos estabilizam; 3 falhas matam
    TESTES_PARA_DECIDIR = 3
    # RC-15 (DD-09): −2 em todo teste de d20 por nível de exaustão
    PENALIDADE_POR_NIVEL = 2
    # DD-10: a volta soma 1 nível, no máximo 5
    EXAUSTAO_MAXIMA_AO_VOLTAR = 5
    # o d8 do sobrevivente SEM classe, o mesmo do `Sobrevivente::PV_BASE` (com classe, o dado dela: `Classe.dado_de_vida`)
    DADO_DE_VIDA = Sobrevivente::PV_BASE
    # A CADÊNCIA (a proposta de DD do L1.14): o turno do 5e são 6 s, contados em tempo REAL; no fator 40 são 4 min de
    # jogo. A volta, 30 s reais depois da morte (≤ 60 s com a ronda de 15 s).
    TURNO_S_REAIS = 6
    RETORNO_S_REAIS = 30
    # o estabilizado que ninguém curou acorda com 1 PV depois de 1d4 horas de jogo (PHB)
    HORAS_PARA_DESPERTAR = '1d4'
    # DD-10: o corpo fica por 30 min reais de jogo online do dono
    CORPO_FICA_MIN = 30
    # dois batimentos mais longe que isto = o dono esteve offline no meio (o buraco não conta para o corpo)
    JANELA_ONLINE_S = 120
    MS_NO_MINUTO = 60_000

    # ───────────────────────────── as regras puras ─────────────────────────────

    def penalidade(exaustao)
      -PENALIDADE_POR_NIVEL * exaustao.to_i
    end

    # Um teste contra a morte (PHB cap. 9): o d20 sem atributo, menos a exaustão; 10+ é sucesso. O 1 natural vale duas
    # falhas; o 20 natural acorda com 1 PV. No 3º sucesso estabiliza; na 3ª falha morre. Estabilizar e acordar zeram os
    # contadores. `desfecho`: `segue`, `estabiliza`, `morre` ou `acorda`.
    def teste_contra_a_morte(sucessos:, falhas:, exaustao:, natural:)
      total = natural + penalidade(exaustao)
      if natural == 20
        return { 'total' => total, 'sucesso' => true, 'sucessos' => 0, 'falhas' => 0, 'desfecho' => 'acorda' }
      end

      sucesso = natural != 1 && total >= CD_CONTRA_A_MORTE
      if sucesso
        sucessos += 1
      else
        falhas += natural == 1 ? 2 : 1
      end
      desfecho = if falhas >= TESTES_PARA_DECIDIR then 'morre'
                 elsif sucessos >= TESTES_PARA_DECIDIR then 'estabiliza'
                 else 'segue'
                 end
      sucessos = falhas = 0 if desfecho == 'estabiliza'
      { 'total' => total, 'sucesso' => sucesso, 'sucessos' => sucessos,
        'falhas' => [falhas, TESTES_PARA_DECIDIR].min, 'desfecho' => desfecho }
    end

    # O dano (PHB cap. 9). De pé: fere ou derruba; a sobra do tamanho do PV máximo mata na hora. Caído: cada dano soma
    # uma falha (o crítico, duas) e tira a estabilidade; o dano do tamanho do PV máximo mata. `desfecho`: `nada`, `fere`,
    # `cai`, `piora` ou `morre`.
    def dano(pv:, pv_max:, falhas:, estabilizado:, dano:, critico: false)
      unless dano.positive?
        return { 'pv' => pv, 'falhas' => falhas, 'estabilizado' => estabilizado, 'desfecho' => 'nada' }
      end

      if pv.positive?
        return { 'pv' => pv - dano, 'falhas' => falhas, 'estabilizado' => false, 'desfecho' => 'fere' } if dano < pv

        desfecho = dano - pv >= pv_max ? 'morre' : 'cai'
        return { 'pv' => 0, 'falhas' => 0, 'estabilizado' => false, 'desfecho' => desfecho }
      end
      return { 'pv' => 0, 'falhas' => falhas, 'estabilizado' => false, 'desfecho' => 'morre' } if dano >= pv_max

      falhas += critico ? 2 : 1
      { 'pv' => 0, 'falhas' => [falhas, TESTES_PARA_DECIDIR].min, 'estabilizado' => false,
        'desfecho' => falhas >= TESTES_PARA_DECIDIR ? 'morre' : 'piora' }
    end

    # A cura soma até o máximo; a do caído o acorda (PHB: qualquer PV acaba a inconsciência).
    def cura(pv:, pv_max:, cura:)
      cura = [cura, 0].max
      { 'pv' => [pv + cura, pv_max].min, 'acorda' => pv.zero? && cura.positive? }
    end

    # A volta (DD-10): os PV cheios e +1 de exaustão, no máximo 5 (quem morreu de exaustão 6 volta com 5). A fome, a
    # sede e o sono ficam como estavam: esta conta não os toca.
    def volta(exaustao:, pv_max:)
      { 'exaustao' => [exaustao + 1, EXAUSTAO_MAXIMA_AO_VOLTAR].min, 'pv' => pv_max }
    end

    # O descanso curto (PHB cap. 8): cada dado de vida gasto cura 1d8 + mod. de CON (no mínimo 0), um por vez, até o
    # máximo; não gasta dado com o PV cheio. `naturais`: os d8 na ordem em que saíram.
    def descanso_curto(pv:, pv_max:, dados_de_vida:, mod_con:, naturais:)
      curas = []
      naturais.each do |natural|
        break if dados_de_vida.zero? || pv >= pv_max

        cura = [natural + mod_con, 0].max
        pv = [pv + cura, pv_max].min
        dados_de_vida -= 1
        curas << cura
      end
      { 'pv' => pv, 'dados_de_vida' => dados_de_vida, 'curas' => curas }
    end

    # Segundos reais → minutos de jogo no fator do mundo, arredondando para cima e no mínimo 1 (a agenda anda em
    # minutos inteiros).
    def minutos_de_jogo(segundos_reais, fator)
      [((segundos_reais * fator) + 59) / 60, 1].max
    end

    # Os minutos online entre dois batimentos (em ms reais): as viradas de minuto do relógio real cruzadas entre um e
    # outro, se o buraco cabe na janela (senão o dono esteve offline e nada conta). Somadas batimento a batimento, dão os
    # minutos online sem guardar fração.
    def minutos_online(anterior_ms, agora_ms, janela_s: JANELA_ONLINE_S)
      return 0 if anterior_ms.nil?

      buraco = agora_ms - anterior_ms
      return 0 if buraco.negative? || buraco > janela_s * 1000

      agora_ms.div(MS_NO_MINUTO) - anterior_ms.div(MS_NO_MINUTO)
    end

    # A Medicina de quem ajuda (SAB, a proficiência se é proficiente, a exaustão), contra a CD 10.
    def total_da_medicina(natural:, mod_sab:, proficiente:, proficiencia:, exaustao:)
      total = natural + mod_sab + (proficiente ? proficiencia : 0) + penalidade(exaustao)
      { 'total' => total, 'sucesso' => total >= CD_MEDICINA }
    end

    # ───────────────────────────── os estados ─────────────────────────────

    def de_pe?(sobrevivente)
      sobrevivente.pv.positive?
    end

    def caido?(sobrevivente)
      sobrevivente.pv.zero? && !sobrevivente.caido_em.nil?
    end

    def estabilizado?(sobrevivente)
      caido?(sobrevivente) && !sobrevivente.estabilizado_em.nil?
    end

    def morto?(sobrevivente)
      sobrevivente.pv.zero? && sobrevivente.caido_em.nil? && !sobrevivente.morto_em.nil?
    end

    # Há um corpo com itens no mapa (o do morto que ainda não voltou, ou o que ficou depois da volta).
    def corpo?(sobrevivente)
      !sobrevivente.morto_em.nil? && sobrevivente.itens.exists?
    end

    def estado(sobrevivente)
      return 'morto' if morto?(sobrevivente)
      return 'estabilizado' if estabilizado?(sobrevivente)
      return 'caido' if caido?(sobrevivente)

      'vivo'
    end

    def para_api(sobrevivente)
      corpo = corpo?(sobrevivente)
      {
        sobrevivente_id: sobrevivente.id,
        nome: sobrevivente.nome,
        estado: estado(sobrevivente),
        pv: sobrevivente.pv,
        pv_max: sobrevivente.pv_max,
        dados_de_vida: sobrevivente.dados_de_vida,
        exaustao: sobrevivente.exaustao,
        caido_em: sobrevivente.caido_em,
        estabilizado_em: sobrevivente.estabilizado_em,
        morto_em: sobrevivente.morto_em,
        sucessos_contra_a_morte: sobrevivente.sucessos_contra_a_morte,
        falhas_contra_a_morte: sobrevivente.falhas_contra_a_morte,
        corpo: corpo ? corpo_para_api(sobrevivente) : nil,
      }
    end

    def corpo_para_api(sobrevivente)
      {
        morto_em: sobrevivente.morto_em,
        min_online: sobrevivente.corpo_min_online,
        fica_min: CORPO_FICA_MIN,
        restam_min: [CORPO_FICA_MIN - sobrevivente.corpo_min_online, 0].max,
        itens: sobrevivente.itens.includes(:item).order(:id).map(&:para_api),
      }
    end

    # ───────────────────────────── o contrato com o L1.11 ─────────────────────────────

    # O descanso longo que fechou (PHB): todos os PV e metade dos dados de vida gastos, no mínimo 1, sem passar do nível
    # (1 no MVP sem classe). Puro: devolve os atributos a gravar.
    def recupera_no_descanso_longo(sobrevivente, nivel: 1)
      recupera = [nivel.div(2), 1].max
      { 'pv' => sobrevivente.pv_max, 'dados_de_vida' => [sobrevivente.dados_de_vida + recupera, nivel].min }
    end

    # A morte (DD-03 corrigida pela DD-10): grava o minuto de jogo; a fome, a sede e o sono ficam como estavam. A volta
    # (≤ 60 s reais, +1 exaustão, no máximo 5) e o corpo (30 min online do dono) são o `morre_e_marca_a_volta!`.
    def morre!(sobrevivente, minuto:)
      sobrevivente.class.transaction do
        # O inventário vira o corpo; nenhuma casa continua vestida pelo morto.
        sobrevivente.equipados.delete_all
        sobrevivente.update!(morto_em: minuto, caido_em: nil, estabilizado_em: nil, pv: 0,
                             sucessos_contra_a_morte: 0, falhas_contra_a_morte: 0)
        Sobreviventes::MagiaDaCaca.encerra_a_concentracao!(sobrevivente) # (doc 52 C5) a Marca e os Passos caem com quem morre
      end
      sobrevivente
    end

    # ───────────────────────────── o que grava ─────────────────────────────

    # A morte inteira (§4.8): o `morre!`, o relógio do corpo do zero (os itens ficam onde estão: o inventário do morto É
    # o corpo) e a volta marcada na agenda para `RETORNO_S_REAIS` depois. A exaustão de agora vai nos dados da volta.
    # Morrer de novo antes de recolher junta o corpo velho no novo (o inventário é um só).
    def morre_e_marca_a_volta!(sobrevivente, minuto:, mundo:, causa: 'exaustao')
      exaustao = sobrevivente.exaustao
      morre!(sobrevivente, minuto: minuto)
      sobrevivente.update!(corpo_min_online: 0)
      marca_a_volta!(sobrevivente, mundo: mundo, exaustao: exaustao)
      Sobreviventes::Telemetria.grava_do_servidor!(sobrevivente, 'tut_morte',
                                                    minuto: minuto, causa: causa, exaustao: exaustao)
      sobrevivente
    end

    # A volta na agenda; idempotente pela chave (a morte deste minuto). Serve de rede para quem chamou só o `morre!`.
    def marca_a_volta!(sobrevivente, mundo:, exaustao: sobrevivente.exaustao)
      return nil unless morto?(sobrevivente)

      Mundo::Agenda::Marca.call(
        mundo,
        minuto: sobrevivente.morto_em + minutos_de_jogo(RETORNO_S_REAIS, mundo.fator),
        tipo: 'retorno',
        chave: "retorno:#{sobrevivente.id}:#{sobrevivente.morto_em}",
        dados: { 'sobrevivente_id' => sobrevivente.id, 'morto_em' => sobrevivente.morto_em, 'exaustao' => exaustao },
      )
    end

    # A volta (o handler `retorno`): a conta da `volta`, e o corpo vazio some (sem item, não há o que recolher).
    def volta!(sobrevivente, conta)
      sobrevivente.update!(pv: conta['pv'], exaustao: conta['exaustao'], caido_em: nil, estabilizado_em: nil,
                           sucessos_contra_a_morte: 0, falhas_contra_a_morte: 0)
      sobrevivente.update!(morto_em: nil, corpo_min_online: 0) unless sobrevivente.itens.exists?
      sobrevivente
    end

    # Cair a 0 PV: inconsciente, os contadores do zero e o primeiro teste um turno depois.
    def cai!(sobrevivente, minuto:, mundo:)
      sobrevivente.update!(pv: 0, caido_em: minuto, estabilizado_em: nil,
                           sucessos_contra_a_morte: 0, falhas_contra_a_morte: 0)
      Sobreviventes::MagiaDaCaca.encerra_a_concentracao!(sobrevivente) # (doc 52 C5) inconsciente: a concentração da caça acaba
      marca_o_teste!(sobrevivente, mundo: mundo, minuto: minuto + turno_em_minutos(mundo))
    end

    def turno_em_minutos(mundo)
      minutos_de_jogo(TURNO_S_REAIS, mundo.fator)
    end

    # O próximo teste contra a morte, um por minuto em cada queda (a chave).
    def marca_o_teste!(sobrevivente, mundo:, minuto:)
      Mundo::Agenda::Marca.call(
        mundo, minuto: minuto, tipo: 'contra_a_morte',
        chave: "contra_a_morte:#{sobrevivente.id}:#{sobrevivente.caido_em}:#{minuto}",
        dados: { 'sobrevivente_id' => sobrevivente.id, 'caido_em' => sobrevivente.caido_em,
                 'a_cada' => turno_em_minutos(mundo) },
      )
    end

    # Há um teste contra a morte desta queda ainda por processar (o despertar não conta).
    def teste_pendente?(sobrevivente, mundo)
      prefixo = "contra_a_morte:#{sobrevivente.id}:#{sobrevivente.caido_em}:"
      mundo.eventos.pendentes.where(tipo: 'contra_a_morte').where('chave LIKE ?', "#{prefixo}%")
           .where.not('chave LIKE ?', "#{prefixo}desperta:%").exists?
    end

    # Estabilizar (3 sucessos ou a Medicina): para de testar, zera os contadores e marca o despertar com 1 PV depois de
    # 1d4 horas de jogo (o dado pela fonte `hmac`, pela chave desta estabilização).
    def estabiliza!(sobrevivente, minuto:, mundo:)
      sobrevivente.update!(estabilizado_em: minuto, sucessos_contra_a_morte: 0, falhas_contra_a_morte: 0)
      base = "sobrevivente:#{sobrevivente.id}:caido:#{sobrevivente.caido_em}:estabilizado:#{minuto}"
      horas = Dados::Rola.call(
        expressao: HORAS_PARA_DESPERTAR, chave: "#{base}:desperta", fonte: :hmac,
        detalhe: { 'desperta' => true },
        contexto: { 'sobrevivente_id' => sobrevivente.id, 'mundo_id' => mundo.id, 'minuto' => minuto },
      ).total
      Mundo::Agenda::Marca.call(
        mundo, minuto: minuto + (horas * 60), tipo: 'contra_a_morte',
        chave: "contra_a_morte:#{sobrevivente.id}:#{sobrevivente.caido_em}:desperta:#{minuto}",
        dados: { 'sobrevivente_id' => sobrevivente.id, 'caido_em' => sobrevivente.caido_em,
                 'estabilizado_em' => minuto, 'fase' => 'desperta', 'horas' => horas },
      )
    end

    # O caído volta a si: 1 PV (o 20 natural, o despertar do estabilizado) ou a cura; os testes param.
    def acorda!(sobrevivente, pv:)
      sobrevivente.update!(pv: pv, caido_em: nil, estabilizado_em: nil,
                           sucessos_contra_a_morte: 0, falhas_contra_a_morte: 0)
    end

    # O dano (no MVP só o `dev` e, na Fase 4, o combate). Devolve a conta da regra `dano`.
    def sofre_dano!(sobrevivente, dano:, minuto:, mundo:, critico: false, testa_concentracao: true)
      raise Recusa, 'o sobrevivente está morto' if morto?(sobrevivente)
      raise Recusa, 'o dano deve ser um inteiro positivo' unless dano.is_a?(Integer) && dano.positive?

      estava_estavel = estabilizado?(sobrevivente)
      conta = dano(pv: sobrevivente.pv, pv_max: sobrevivente.pv_max, falhas: sobrevivente.falhas_contra_a_morte,
                   estabilizado: estava_estavel, dano: dano, critico: critico)
      case conta['desfecho']
      when 'fere'
        sobrevivente.update!(pv: conta['pv'])
        # (doc 52 C6.1) ferido com a Marca ou os Passos de pé: o TR de CON da concentração da caça
        # (C6.2d, E3) o desfecho da luta passa `testa_concentracao: false`: o TR de CON já foi o do motor, golpe a golpe, no cliente
        teste = testa_concentracao ? MagiaDaCaca.teste_de_concentracao!(sobrevivente, dano: dano, minuto: minuto, mundo: mundo) : nil
        conta = conta.merge('concentracao' => teste) if teste
      when 'cai' then cai!(sobrevivente, minuto: minuto, mundo: mundo)
      when 'morre' then morre_e_marca_a_volta!(sobrevivente, minuto: minuto, mundo: mundo, causa: 'dano')
      when 'piora'
        sobrevivente.update!(falhas_contra_a_morte: conta['falhas'], estabilizado_em: nil)
        # o estabilizado tinha parado de testar: o dano recomeça os testes, a não ser que o teste marcado antes da
        # estabilização ainda esteja pendente (ele segue a corrente; marcar outro testaria em dobro)
        if estava_estavel && !teste_pendente?(sobrevivente, mundo)
          marca_o_teste!(sobrevivente, mundo: mundo, minuto: minuto + turno_em_minutos(mundo))
        end
      end
      conta
    end

    # A cura (no MVP só o `dev`; as poções e a magia, Depois). O morto não se cura: volta pela agenda.
    def cura!(sobrevivente, cura:)
      raise Recusa, 'o sobrevivente está morto' if morto?(sobrevivente)
      raise Recusa, 'a cura deve ser um inteiro positivo' unless cura.is_a?(Integer) && cura.positive?

      conta = cura(pv: sobrevivente.pv, pv_max: sobrevivente.pv_max, cura: cura)
      if conta['acorda']
        acorda!(sobrevivente, pv: conta['pv'])
      else
        sobrevivente.update!(pv: conta['pv'])
      end
      conta
    end

    # Estabilizar o outro (PHB: a ação de primeiros socorros, Sabedoria (Medicina) CD 10), por um sobrevivente de pé da
    # mesma vila. Uma tentativa por ajudante em cada turno da queda (a chave da rolagem): repetir o pedido no mesmo turno
    # devolve a mesma rolagem. Devolve `[rolagem, estabilizou?]`.
    def estabiliza_o_outro!(alvo, ajudante:, minuto:, mundo:)
      raise Recusa, 'não dá para estabilizar a si mesmo' if alvo.id == ajudante.id
      raise Recusa, 'o sobrevivente é de outra vila' unless alvo.vila_id == ajudante.vila_id
      raise Recusa, 'quem ajuda precisa estar de pé' unless de_pe?(ajudante)

      turno = caido?(alvo) ? (minuto - alvo.caido_em).div(turno_em_minutos(mundo)) : nil
      chave = "sobrevivente:#{alvo.id}:caido:#{alvo.caido_em}:medicina:#{ajudante.id}:turno:#{turno}"
      gravada = caido?(alvo) && Dados::Rolagem.find_by(chave: chave)
      return [gravada, gravada.detalhe['sucesso'] == true] if gravada
      raise Recusa, 'o sobrevivente não está caído' unless caido?(alvo)
      raise Recusa, 'o sobrevivente já está estabilizado' if estabilizado?(alvo)

      rolagem = Dados::Teste.call(
        chave: chave, atributo: ajudante.modificador('wis'), proficiencia: Sobrevivente::PROFICIENCIA,
        proficiente: ajudante.proficiente?('medicine'), situacional: penalidade(ajudante.exaustao),
        cd: CD_MEDICINA, fonte: :hmac,
        contexto: { 'alvo_id' => alvo.id, 'ajudante_id' => ajudante.id, 'mundo_id' => mundo.id, 'minuto' => minuto,
                    'pericia' => 'medicine' },
      )
      sucesso = rolagem.detalhe['sucesso'] == true
      estabiliza!(alvo, minuto: minuto, mundo: mundo) if sucesso
      [rolagem, sucesso]
    end

    # O descanso curto (§4.7): gasta até `dados` dados de vida, um d8 + mod. de CON cada, parando no PV cheio. Os dados
    # pela fonte `hmac`, um por dado de vida (a chave leva o minuto e quantos restavam). Devolve `[conta, rolagens]`.
    #
    # ⚠️ O MVP cura no pedido: a 1 h de jogo do descanso (90 s reais) não é cobrada (a proposta de DD no relatório).
    def descansa_curto!(sobrevivente, dados:, minuto:)
      raise Recusa, 'só quem está de pé descansa' unless de_pe?(sobrevivente)
      # o guerreiro que só gastou o Retomar o Fôlego descansa para recuperá-lo, mesmo com o PV cheio ou sem dado de vida (R6)
      # o Bruxo, igual, só pelo pacto gasto (doc 52 C6.2a)
      so_o_folego = (Classe.folego_a_recarregar?(sobrevivente) || LivroDeEspacos.pacto_a_recarregar?(sobrevivente)) &&
                    (sobrevivente.pv >= sobrevivente.pv_max || !sobrevivente.dados_de_vida.positive?)
      raise Recusa, 'não há dado de vida para gastar' unless sobrevivente.dados_de_vida.positive? || so_o_folego
      raise Recusa, 'os PV já estão cheios' if sobrevivente.pv >= sobrevivente.pv_max && !so_o_folego
      raise Recusa, 'gaste ao menos 1 dado de vida' unless dados.is_a?(Integer) && (dados.positive? || (so_o_folego && dados.zero?))

      mod_con = sobrevivente.modificador('con')
      dv = Classe.dado_de_vida(sobrevivente)
      expressao = mod_con.zero? ? "1d#{dv}" : "1d#{dv}#{mod_con.negative? ? mod_con : "+#{mod_con}"}"
      pv = sobrevivente.pv
      restam = sobrevivente.dados_de_vida
      rolagens = []
      [dados, restam].min.times do
        break if pv >= sobrevivente.pv_max

        rolagem = Dados::Rola.call(
          expressao: expressao, chave: "sobrevivente:#{sobrevivente.id}:descanso_curto:#{minuto}:dv:#{restam}",
          fonte: :hmac, detalhe: { 'descanso_curto' => true, 'mod_con' => mod_con },
          contexto: { 'sobrevivente_id' => sobrevivente.id, 'minuto' => minuto },
        )
        rolagens << rolagem
        um = descanso_curto(pv: pv, pv_max: sobrevivente.pv_max, dados_de_vida: restam, mod_con: mod_con,
                            naturais: [rolagem.dados.first['rolagens'].first])
        pv = um['pv']
        restam = um['dados_de_vida']
      end
      conta = descanso_curto(pv: sobrevivente.pv, pv_max: sobrevivente.pv_max, dados_de_vida: sobrevivente.dados_de_vida,
                             mod_con: mod_con, naturais: rolagens.map { |r| r.dados.first['rolagens'].first })
      sobrevivente.update!(pv: conta['pv'], dados_de_vida: conta['dados_de_vida'], folego_gasto: false)
      LivroDeEspacos.descanso_curto!(sobrevivente) # o pacto do Bruxo volta no descanso curto (doc 52 C6.2a)
      Acampamento.salva_no_descanso!(sobrevivente, minuto: minuto) # perto de uma fogueira acesa, ela vira a salva (doc 54 S5a)
      [conta, rolagens]
    end

    # O relógio do corpo (DD-10): anda só com o dono online. Quem grava o batimento (o L1.11) chama isto com o batimento
    # ANTERIOR, antes de gravar o novo; somado batimento a batimento, dá os minutos online. Chegou a 30, o corpo some com
    # os itens. Devolve o que mudou (nada sem corpo).
    def conta_o_corpo!(sobrevivente, anterior:, agora:)
      return { 'corpo' => false } unless corpo?(sobrevivente)

      anda = minutos_online(anterior && Mundo::Relogio.ms(anterior), Mundo::Relogio.ms(agora))
      minutos = sobrevivente.corpo_min_online + anda
      sobrevivente.update!(corpo_min_online: [minutos, CORPO_FICA_MIN].min) if anda.positive?
      sumiu = minutos >= CORPO_FICA_MIN
      some_o_corpo!(sobrevivente) if sumiu
      { 'corpo' => !sumiu, 'corpo_min_online' => [minutos, CORPO_FICA_MIN].min, 'sumiu' => sumiu }
    end

    # O corpo que passou do tempo some com o que carregava.
    def some_o_corpo!(sobrevivente)
      sobrevivente.itens.destroy_all
      atributos = { corpo_min_online: 0 }
      atributos[:morto_em] = nil unless morto?(sobrevivente)
      sobrevivente.update!(atributos)
    end

    # Recolher o corpo (DD-10: qualquer um, dentro dos 30 min online do dono). O dono que voltou pega tudo de volta (os
    # itens nem se movem); o outro leva tudo para o inventário dele (a carga do L2.7b ainda não conta). Devolve os itens
    # recolhidos (`para_api` de cada linha, antes de mover).
    def recolhe_o_corpo!(dono, por:)
      raise Recusa, 'o sobrevivente é de outra vila' unless dono.vila_id == por.vila_id
      raise Recusa, 'não há corpo para recolher' unless corpo?(dono)
      if dono.corpo_min_online >= CORPO_FICA_MIN
        some_o_corpo!(dono)
        raise Recusa, 'o corpo já se foi'
      end
      raise Recusa, 'quem recolhe precisa estar de pé' unless de_pe?(por)

      itens = dono.itens.includes(:item).order(:id).to_a
      recolhidos = itens.map(&:para_api)
      if por.id != dono.id
        raise Recusa, 'recolha o seu próprio corpo primeiro' if corpo?(por)

        itens.each do |linha|
          destino = por.itens.find_or_initialize_by(item_id: linha.item_id)
          destino.quantidade = destino.new_record? ? linha.quantidade : destino.quantidade + linha.quantidade
          destino.save!
          linha.destroy!
        end
      end
      # o morto que ainda não voltou guarda o `morto_em` para a volta (que acha o corpo vazio e o apaga)
      dono.update!(morto_em: nil, corpo_min_online: 0) unless morto?(dono)
      recolhidos
    end
  end
end
