# frozen_string_literal: true

module Sobreviventes
  # A FAIXA TÉRMICA, a FOGUEIRA e o ABRIGO, só a conta (L1.13; `sobrevivencia.md` §4.5, §4.10, §4.11, §4.13 e §11;
  # DD-07). O config é `config/mundo/termica.json`; a base por estação × dia/noite é a `faixa_termica` do bioma na ficha
  # da região (`config/mundo/regioes/argoba.yml`).
  #
  # Só REGRAS PURAS, em inteiros (plano D11): o minuto de jogo vem de quem chama, o dado também. Os mesmos casos do front
  # (`config/mundo/termica_casos.json`, `front-lafiga/src/jogo/regras/termica.ts`). Quem grava: `Sobreviventes::Acampamento`
  # (as ações e a leitura) e a agenda (`hora_gelada`, `fogueira_apaga`, `clima`).
  #
  # - **A faixa** = a base + as correções do §4.5, SOMADAS e depois presas entre QUENTE e GELADA: a luz plena de uma
  #   fogueira acesa +1 (várias não somam), o abrigo +N (o alpendre +1), a cama de folhas +1 (só dentro do abrigo), o
  #   molhado −1 e o vento forte −1. A chuva não muda a base: ela entra pelo molhado.
  # - **Os crepúsculos** (o amanhecer, das 4h às 6h, e o anoitecer, das 18h às 20h) vão da faixa de um período à do
  #   outro, um passo por vez, arredondando na metade.
  # - **A luz plena** da fogueira é a da tocha: 6 m = 4 células, na elipse do chão da RA-41 (o eixo vertical pela
  #   metade): `dx² + (2·dy)² ≤ 4²`.
  module Termica
    module_function

    CONFIG = JSON.parse(File.read(Rails.root.join('config/mundo/termica.json'))).freeze
    FAIXAS = Necessidades::FAIXAS
    CORRECOES = CONFIG.fetch('correcoes').freeze
    CREPUSCULOS = CONFIG.fetch('crepusculos').freeze
    LUZ_PLENA_CELULAS = CONFIG.dig('luz_plena', 'celulas')
    ACHATAMENTO_INVERSO = CONFIG.dig('luz_plena', 'achatamento_inverso')
    FOGUEIRA = CONFIG.fetch('fogueira').freeze
    MINUTOS_POR_ITEM = FOGUEIRA.fetch('minutos_por_item').freeze
    # a FERRAMENTA de acender (DD-114, o P02 do tutorial): a lasca no inventário de quem acende; não se gasta
    FERRAMENTA = FOGUEIRA.fetch('ferramenta')
    SEM_LASCA = 'falta a lasca de pedra no inventário para acender'
    PECAS = CONFIG.fetch('pecas').freeze
    SOBRE = CONFIG.fetch('sobre').freeze
    SECAR = CONFIG.fetch('secar').freeze
    CHUVAS = CONFIG.fetch('chuvas').freeze
    SEM_CHUVA = 'nenhuma'
    CHUVA_FORTE = 'forte'
    FRIO_NO_DESCANSO = CONFIG.fetch('frio_no_descanso').freeze
    POR_DO_SOL = CONFIG.fetch('por_do_sol').freeze
    FOGUEIRA_PECA = 'fogueira_apagada'
    ALPENDRE = 'alpendre'
    # a CASA da vila da coluna (R2, DD-188): o servidor a semeia; abriga como o alpendre (lugares e faixas do bloco)
    CASA = 'casa'
    # a CASA PEQUENA que o Tomé ergue (R7, a casa 4): 2 lugares, +2 faixas, no mesmo molde da casa da vila
    CASA_PEQUENA = 'casa_pequena'
    ABRIGOS = [ALPENDRE, CASA, CASA_PEQUENA].freeze
    # o MARCO de pedra da trilha até a vila da coluna: só a pegada (1×1), sem estado
    MARCO = 'marco'
    # a BANCADA de trabalho (DD-186): a estação das receitas `bancada`; sem estado aceso, só a pegada
    BANCADA = 'bancada'
    # as OFICINAS dos artesãos (R7): peças que o jogador põe dentro da vila, cada uma ligada ao seu artesão
    CARPINTARIA = 'carpintaria'
    FORJA = 'forja_de_pedra'
    VARAL = 'varal_de_curtir'
    # a horta (os canteiros que se cavam), o veio de ferro (o servidor o põe) e a torre com sino do dia 10
    CANTEIRO = 'canteiro'
    VEIO = 'veio_de_ferro'
    TORRE = 'torre_da_palicada'
    MINUTOS_NO_DIA = Mundo::Relogio::MINUTOS_NO_DIA

    # a peça que o kit põe no bloco (ou nil: o kit vai SOBRE outra peça, ou não se coloca)
    def peca_do_kit(api_index)
      PECAS.find { |_, p| p['kit'] == api_index.to_s }&.first
    end

    # ───────────────────────────── a faixa (§4.5, §6) ─────────────────────────────

    # A tabela da ficha: estação → { dia, noite }.
    def tabela
      Regioes::Ficha.de(CONFIG.fetch('regiao')).dig('biomas', CONFIG.fetch('bioma'), 'faixa_termica') ||
        raise(ArgumentError, "a ficha #{CONFIG['regiao']} não tem faixa_termica em #{CONFIG['bioma']}")
    end

    # A base da faixa na estação e no minuto do dia.
    def base(estacao:, minuto_do_dia:, tabela: self.tabela)
      t = tabela.fetch(estacao.to_s)
      dia = FAIXAS.index(t.fetch('dia'))
      noite = FAIXAS.index(t.fetch('noite'))
      m = minuto_do_dia % MINUTOS_NO_DIA
      ini_a, fim_a = CREPUSCULOS.fetch('amanhecer')
      ini_n, fim_n = CREPUSCULOS.fetch('anoitecer')
      indice = if m >= fim_a && m < ini_n then dia
               elsif m >= ini_a && m < fim_a then interpola(noite, dia, m - ini_a, fim_a - ini_a)
               elsif m >= ini_n && m < fim_n then interpola(dia, noite, m - ini_n, fim_n - ini_n)
               else noite
               end
      FAIXAS[indice]
    end

    # de um índice ao outro, arredondando na metade (a divisão inteira para baixo, a mesma do `Math.floor`)
    def interpola(de, para, decorrido, duracao)
      de + ((para - de) * decorrido + (duracao / 2)).div(duracao)
    end

    # A faixa com as correções, e cada parte (para o HUD mostrar por que).
    #
    # A ROUPA (R7, RC-05): `roupa:` é a proteção contra o frio N da peça vestida (a capa de pele, `props['frio']`); soma +N. A
    # parte `roupa` só aparece quando é > 0, para os casos antigos de `termica_casos.json` seguirem iguais.
    def faixa(base:, fogueira: false, abrigo_faixas: 0, cama: false, molhado: false, vento_forte: false, roupa: 0)
      abrigo = abrigo_faixas.to_i
      partes = {
        'fogueira' => fogueira ? CORRECOES.fetch('fogueira') : 0,
        'abrigo' => abrigo,
        'cama' => cama && abrigo.positive? ? CORRECOES.fetch('cama') : 0,
        'molhado' => molhado ? CORRECOES.fetch('molhado') : 0,
        'vento_forte' => vento_forte ? CORRECOES.fetch('vento_forte') : 0,
      }
      partes['roupa'] = roupa.to_i if roupa.to_i.positive?
      correcao = partes.values.sum
      { 'base' => base.to_s, 'partes' => partes, 'correcao' => correcao, 'faixa' => Necessidades.faixa(base, correcao) }
    end

    # (dx, dy) em células, da fogueira até a pessoa
    def na_luz_plena?(dx:, dy:)
      (dx * dx) + ((ACHATAMENTO_INVERSO * dy)**2) <= LUZ_PLENA_CELULAS * LUZ_PLENA_CELULAS
    end

    # ───────────────────────────── o clima e o molhado (§4.13) ─────────────────────────────

    # a chuva do clima no minuto (o clima vale de `desde` até antes de `ate`)
    def chuva(clima, minuto)
      c = clima || {}
      return SEM_CHUVA unless vigente?(c, minuto) && CHUVAS.include?(c['chuva'])

      c['chuva']
    end

    def vento_forte?(clima, minuto)
      c = clima || {}
      vigente?(c, minuto) && c['vento_forte'] == true
    end

    def vigente?(clima, minuto)
      (!clima['desde'].is_a?(Integer) || minuto >= clima['desde']) && (!clima['ate'].is_a?(Integer) || minuto < clima['ate'])
    end

    # Molhado: na chuva e fora do abrigo, ou ainda secando.
    def molhado?(molhado_ate:, minuto:, chuva:, abrigado:)
      (chuva.to_s != SEM_CHUVA && !abrigado) || Necessidades.molhado?(molhado_ate: molhado_ate, minuto: minuto)
    end

    # O prazo novo do molhado: na chuva e fora do abrigo, segue (a chuva molha de novo a cada minuto); seco, segue; senão
    # seca em 10 min ao fogo ou no abrigo e em 1 h ao ar livre, e nunca depois do prazo que já tinha.
    def seca(molhado_ate:, minuto:, molhado:, na_chuva:, abrigado:, ao_fogo:)
      return molhado_ate if !molhado || (na_chuva && !abrigado)

      alvo = minuto + (abrigado || ao_fogo ? SECAR.fetch('ao_fogo_ou_abrigo_min') : SECAR.fetch('ao_ar_min'))
      atual = Necessidades.molhado?(molhado_ate: molhado_ate, minuto: minuto) ? molhado_ate : nil
      atual ? [atual, alvo].min : alvo
    end

    # ───────────────────────────── a fogueira (§4.10, §4.11) ─────────────────────────────

    def acesa?(fogueira, minuto)
      fogueira['acesa'] == true && fogueira['apaga_em'].is_a?(Integer) && fogueira['apaga_em'] > minuto
    end

    # o combustível que resta, em minutos de jogo
    def restante(fogueira, minuto)
      return fogueira['combustivel_min'].to_i unless fogueira['acesa'] == true

      [fogueira['apaga_em'].to_i - minuto, 0].max
    end

    # A lenha molhada: sem coifa, na chuva e apagada (a chama acesa seca a sua lenha); ou ainda secando.
    def molhada?(fogueira, chuva:, minuto:)
      (fogueira['coifa'] != true && chuva.to_s != SEM_CHUVA && !acesa?(fogueira, minuto)) ||
        (fogueira['molhada_ate'].is_a?(Integer) && fogueira['molhada_ate'] > minuto)
    end

    # SAB (Sobrevivência) CD 10; a lenha molhada +5
    def cd_para_acender(molhada:)
      FOGUEIRA.fetch('cd') + (molhada ? FOGUEIRA.fetch('cd_molhada_mais') : 0)
    end

    # Pode acender? → nil ou o motivo da recusa. `tem_lasca`: a ferramenta (`FERRAMENTA`) no inventário de quem acende
    # (DD-114); é requisito, sem bônus no dado, e não se gasta.
    def recusa_de_acender(fogueira, chuva:, minuto:, tem_lasca:)
      return 'a fogueira já está acesa' if acesa?(fogueira, minuto)
      return SEM_LASCA unless tem_lasca
      return 'a fogueira não tem combustível: alimente com graveto ou lenha' unless restante(fogueira, minuto).positive?
      return 'a chuva forte apaga a fogueira sem coifa' if chuva.to_s == CHUVA_FORTE && fogueira['coifa'] != true

      nil
    end

    # Os minutos de jogo de uma tentativa (10 s reais), e a janela da tentativa: a mesma janela rola o mesmo dado.
    def minutos_da_tentativa(fator)
      Saude.minutos_de_jogo(FOGUEIRA.fetch('tentativa_s'), fator)
    end

    def tentativa(minuto:, fator:)
      minuto / minutos_da_tentativa(fator)
    end

    # Alimentar: a lenha primeiro, depois o graveto, só o que cabe até o máximo (10 h). → o que gasta e o que resta.
    def alimenta(restante:, graveto: 0, lenha: 0)
      folga = [FOGUEIRA.fetch('maximo_min') - restante, 0].max
      n_lenha = [lenha.to_i, folga / MINUTOS_POR_ITEM.fetch('lenha')].min
      folga -= n_lenha * MINUTOS_POR_ITEM.fetch('lenha')
      n_graveto = [graveto.to_i, folga / MINUTOS_POR_ITEM.fetch('graveto')].min
      gasta = { 'lenha' => n_lenha, 'graveto' => n_graveto }.select { |_, n| n.positive? }
      novo = restante + (n_lenha * MINUTOS_POR_ITEM.fetch('lenha')) + (n_graveto * MINUTOS_POR_ITEM.fetch('graveto'))
      { 'cabe' => gasta.any?, 'gasta' => gasta, 'restante' => novo }
    end

    # A fogueira apagada no minuto (à mão, pela chuva ou pelo fim do combustível): o que restava fica nela.
    def apagada(fogueira, minuto)
      fogueira.except('desde', 'apaga_em').merge('acesa' => false, 'combustivel_min' => restante(fogueira, minuto))
    end

    # A fogueira acesa no minuto, com o que resta.
    def acendida(fogueira, minuto)
      resta = restante(fogueira, minuto)
      fogueira.except('molhada_ate').merge('acesa' => true, 'desde' => minuto, 'combustivel_min' => resta,
                                           'apaga_em' => minuto + resta)
    end

    # ───────────────────────────── dormir no frio (§4.5, RC-07) ─────────────────────────────

    # os minutos em que o descanso se amostra: de hora em hora desde o deitar, mais o fim
    def amostras_do_descanso(deitado_em:, fim:)
      passo = FRIO_NO_DESCANSO.fetch('amostra_min')
      (0..((fim - deitado_em) / passo)).map { |i| deitado_em + (i * passo) }.push(fim).uniq
    end

    # a faixa mais fria de uma lista
    def pior(faixas)
      FAIXAS[faixas.map { |f| FAIXAS.index(f.to_s) || raise(ArgumentError, "faixa desconhecida: #{f.inspect}") }.max]
    end

    # Dormir em FRIA ou pior: CON CD 10 no fim; na falha o descanso não conta (a falha não dá exaustão).
    def frio_no_descanso(faixa:, sucesso: nil)
      pede = FAIXAS.index(faixa.to_s) >= FAIXAS.index(FRIO_NO_DESCANSO.fetch('a_partir_de'))
      { 'pede' => pede, 'cd' => pede ? FRIO_NO_DESCANSO.fetch('cd') : nil, 'conta' => !pede || sucesso == true }
    end

    # ───────────────────────────── o aviso do pôr do sol (§11) ─────────────────────────────

    # 90 s reais antes das 18h, "o fogo dura N min" (o maior combustível das fogueiras acesas por perto, ou nil).
    def aviso_do_por_do_sol(minuto:, fator:, fogo_dura_min: nil)
      aviso_min = Saude.minutos_de_jogo(POR_DO_SOL.fetch('aviso_s'), fator)
      do_dia = minuto % MINUTOS_NO_DIA
      hora = POR_DO_SOL.fetch('minuto_do_dia')
      em = minuto - do_dia + hora + (do_dia < hora ? 0 : MINUTOS_NO_DIA)
      faltam = em - minuto
      { 'ativo' => faltam <= aviso_min, 'por_do_sol_em' => em, 'faltam_min' => faltam, 'aviso_min' => aviso_min,
        'fogo_dura_min' => fogo_dura_min }
    end
  end
end
