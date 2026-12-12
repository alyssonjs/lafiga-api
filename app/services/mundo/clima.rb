# frozen_string_literal: true

class Mundo
  # O CLIMA pela semente e pela estação, só a conta (L1.9; `sobrevivencia.md` §4.13 e §4.14; DD-12, DD-35, DD-69). O
  # config é `config/mundo/clima.json`; a mesma conta está no front (`front-lafiga/src/jogo/regras/clima.ts`), e os dois
  # passam pelos mesmos casos (`config/mundo/clima_casos.json`).
  #
  # Só REGRAS PURAS, em inteiros (plano D11): os 10d100 vêm de quem chama (a agenda os rola pela fonte `hmac`, um rolo
  # por semente e por dia: `Mundo::Agenda::Clima.dados_do_dia`), a estação também (`Mundo::Estacao.estado`).
  #
  # - **O dia do clima** vai das 4h às 4h (a virada, §4.15): `dia_do_clima(minuto)` e `janela(dia)`. Nenhum episódio
  #   passa do fim da janela, então os dias não se sobrepõem.
  # - **As chances** são as da estação, em %, e andam pela ponte de 40 dias (`Estacao`): `de + (para − de) × passo ÷ 40`,
  #   arredondando para baixo. Fora da ponte, as da estação.
  # - **Os episódios** do dia, na ordem dos dados: `[0]` chove?, `[1]` forte?, `[2]` o início, `[3]` a duração, `[4]` o
  #   vento forte; `[5]` uma segunda chuva? (ou, no dia sem chuva, a ventania?), `[6]` o intervalo depois da primeira (ou
  #   o início da ventania), `[7]` a duração, `[8]` forte?, `[9]` o vento. A chuva forte com vento é a tempestade.
  # - **A primeira noite** (DD-12): no dia da chegada (`dia_da_chegada`: a primeira noite cujas 19h ainda não passaram),
  #   só uma chuva fraca à noite (começa entre 19h e 21h, dura de 4 h a 7 h), sem vento.
  # - **Para as tarefas** (`para_as_tarefas`): o que o clima faz no trabalho, por exposição; o L2.x lê, ninguém consome.
  module Clima
    module_function

    CONFIG = JSON.parse(File.read(Rails.root.join('config/mundo/clima.json'))).freeze
    VERSAO = CONFIG.fetch('versao')
    INICIO_DA_JANELA = CONFIG.dig('janela', 'inicio_min')
    DURACAO_DA_JANELA = CONFIG.dig('janela', 'duracao_min')
    EXPRESSAO = CONFIG.dig('dados', 'expressao')
    QUANTOS = CONFIG.dig('dados', 'quantos')
    LADOS = CONFIG.dig('dados', 'lados')
    DIAS_DA_PONTE = CONFIG.fetch('dias_da_ponte')
    ESTACOES = CONFIG.fetch('estacoes').freeze
    PASSO = CONFIG.fetch('passo_min').freeze
    DURACAO = CONFIG.fetch('duracao_min').freeze
    INTERVALO = CONFIG.fetch('intervalo_min').freeze
    MINIMO = CONFIG.fetch('minimo_min')
    PRIMEIRA_NOITE = CONFIG.fetch('primeira_noite').freeze
    TAREFAS = CONFIG.fetch('tarefas').freeze
    MINUTOS_NO_DIA = Relogio::MINUTOS_NO_DIA
    SEM_CHUVA = 'nenhuma'

    # ───────────────────────────── o dia do clima ─────────────────────────────

    # o dia do clima que contém o minuto (antes das 4h do dia 0, o −1)
    def dia_do_clima(minuto)
      (minuto - INICIO_DA_JANELA).div(MINUTOS_NO_DIA)
    end

    def janela(dia)
      inicio = (dia * MINUTOS_NO_DIA) + INICIO_DA_JANELA
      { 'inicio' => inicio, 'fim' => inicio + DURACAO_DA_JANELA }
    end

    # O dia da PRIMEIRA NOITE de quem chega no minuto (DD-12): a primeira noite cujo começo mais cedo (19h) ainda não
    # passou — chegar antes das 19h, a de hoje; das 19h às 4h, a do dia seguinte.
    def dia_da_chegada(minuto)
      dia = dia_do_clima(minuto)
      minuto < (dia * MINUTOS_NO_DIA) + PRIMEIRA_NOITE['inicio'].first ? dia : dia + 1
    end

    # ───────────────────────────── as chances ─────────────────────────────

    # `estacao`: { 'de', 'para', 'passo_da_ponte' } (o `Mundo::Estacao.estado`). → as chances do dia, em %.
    def chances(estacao)
      de = ESTACOES.fetch(estacao.fetch('de').to_s)
      para = ESTACOES.fetch(estacao.fetch('para').to_s)
      passo = estacao.fetch('passo_da_ponte')
      raise ArgumentError, "passo da ponte inválido: #{passo.inspect}" unless passo.is_a?(Integer) && passo.between?(0, DIAS_DA_PONTE)

      mistura = ->(a, b) { a + ((b - a) * passo).div(DIAS_DA_PONTE) }
      {
        'chuva' => mistura.call(de['chuva'], para['chuva']),
        'forte' => mistura.call(de['forte'], para['forte']),
        'segunda' => mistura.call(de['segunda'], para['segunda']),
        'vento' => de['vento'].keys.to_h { |k| [k, mistura.call(de['vento'][k], para['vento'][k])] },
      }
    end

    # ───────────────────────────── os episódios ─────────────────────────────

    # O clima do dia: a janela, as chances e os episódios ({ inicio, fim, duracao_min, chuva, vento_forte, tipo }, em
    # minutos do mundo, na ordem). `dados`: os 10d100 (1 a 100).
    def do_dia(dia:, estacao:, dados:, primeira_noite: false)
      confere_os_dados!(dados)
      j = janela(dia)
      c = chances(estacao)
      episodios = primeira_noite ? [primeira(dia, dados, j)].compact : sorteados(dados, c, j)
      {
        'dia' => dia, 'versao' => VERSAO, 'janela' => j,
        'estacao' => { 'de' => estacao['de'].to_s, 'para' => estacao['para'].to_s, 'passo_da_ponte' => estacao['passo_da_ponte'] },
        'chances' => c, 'primeira_noite' => primeira_noite == true, 'episodios' => episodios,
      }
    end

    def sorteados(d, c, j)
      return ventania(d, c, j) unless d[0] <= c['chuva']

      chuva = d[1] <= c['forte'] ? 'forte' : 'fraca'
      inicio = j['inicio'] + degrau(d[2], 0, DURACAO_DA_JANELA - PASSO['inicio'], PASSO['inicio'])
      primeira = episodio(inicio, degrau(d[3], *DURACAO.fetch(chuva), PASSO['duracao']), chuva, d[4] <= c['vento'][chuva], j)
      return [primeira].compact unless primeira && d[5] <= c['segunda']

      chuva2 = d[8] <= c['forte'] ? 'forte' : 'fraca'
      inicio2 = primeira['fim'] + degrau(d[6], *INTERVALO, PASSO['duracao'])
      segunda = episodio(inicio2, degrau(d[7], *DURACAO.fetch(chuva2), PASSO['duracao']), chuva2, d[9] <= c['vento'][chuva2], j)
      [primeira, segunda].compact
    end

    # o dia sem chuva: a ventania, ou nada
    def ventania(d, c, j)
      return [] unless d[5] <= c['vento']['sem_chuva']

      inicio = j['inicio'] + degrau(d[6], 0, DURACAO_DA_JANELA - PASSO['inicio'], PASSO['inicio'])
      [episodio(inicio, degrau(d[7], *DURACAO.fetch('sem_chuva'), PASSO['duracao']), SEM_CHUVA, true, j)].compact
    end

    # DD-12: a chuva fraca da noite da chegada (o início em minuto do dia)
    def primeira(dia, d, j)
      p = PRIMEIRA_NOITE
      inicio = (dia * MINUTOS_NO_DIA) + degrau(d[2], *p['inicio'], PASSO['inicio'])
      episodio(inicio, degrau(d[3], *p['duracao'], PASSO['duracao']), p['chuva'], p['vento_forte'] == true, j)
    end

    # o episódio cortado pelo fim da janela; curto demais (ou fora dela), nenhum
    def episodio(inicio, duracao, chuva, vento_forte, janela)
      fim = [inicio + duracao, janela['fim']].min
      return nil if inicio < janela['inicio'] || fim - inicio < MINIMO

      { 'inicio' => inicio, 'fim' => fim, 'duracao_min' => fim - inicio, 'chuva' => chuva, 'vento_forte' => vento_forte,
        'tipo' => tipo(chuva, vento_forte) }
    end

    # o d100 em degraus de `passo`, de `minimo` (1) a `maximo` (100)
    def degrau(dado, minimo, maximo, passo)
      raise ArgumentError, "degrau inválido: #{minimo}..#{maximo} de #{passo}" unless ((maximo - minimo) % passo).zero? && maximo >= minimo

      n = ((maximo - minimo) / passo) + 1
      minimo + (((dado - 1) * n).div(LADOS) * passo)
    end

    # firme · ventania · chuva_fraca · chuva_forte · tempestade (a forte com vento)
    def tipo(chuva, vento_forte)
      chuva = chuva.to_s
      return 'tempestade' if chuva == 'forte' && vento_forte == true
      return (vento_forte == true ? 'ventania' : 'firme') if chuva == SEM_CHUVA

      "chuva_#{chuva}"
    end

    def confere_os_dados!(dados)
      ok = dados.is_a?(Array) && dados.size == QUANTOS && dados.all? { |x| x.is_a?(Integer) && x.between?(1, LADOS) }
      raise ArgumentError, "os dados do clima são #{QUANTOS} inteiros de 1 a #{LADOS}: #{dados.inspect}" unless ok
    end

    # ───────────────────────────── a leitura ─────────────────────────────

    # o episódio que vale no minuto (de `inicio` até antes de `fim`), ou nil
    def vigente(episodios, minuto)
      episodios.find { |e| minuto >= e['inicio'] && minuto < e['fim'] }
    end

    # o primeiro episódio que começa depois do minuto, ou nil
    def proximo(episodios, minuto)
      episodios.select { |e| e['inicio'] > minuto }.min_by { |e| e['inicio'] }
    end

    # ───────────────────────────── para as tarefas (L2.x) ─────────────────────────────

    # O que o clima faz no trabalho, por exposição do posto. Hoje ninguém consome (DD-35: o MVP não mexe na CD).
    def para_as_tarefas(chuva:, vento_forte:)
      t = tipo(chuva, vento_forte)
      severo = TAREFAS.fetch('severo').include?(t)
      efeitos = []
      efeitos << TAREFAS.dig('efeitos', "chuva_#{chuva}") if chuva.to_s != SEM_CHUVA
      efeitos << TAREFAS.dig('efeitos', 'vento_forte') if vento_forte == true
      efeitos.compact!
      ar_livre = {
        'mod_cd' => TAREFAS.fetch('mod_cd'), 'rendimento_pct' => TAREFAS.fetch('rendimento_pct'),
        'molha' => efeitos.any? { |e| e['molha'] }, 'apaga_chama_exposta' => efeitos.any? { |e| e['apaga_chama_exposta'] },
        'desvantagem' => efeitos.flat_map { |e| e['desvantagem'] }.uniq,
        'desvantagem_no_trabalho' => severo && TAREFAS.fetch('desvantagem_no_trabalho_no_severo') == true,
      }
      coberto = ar_livre.merge('molha' => false, 'apaga_chama_exposta' => false, 'desvantagem' => [],
                               'desvantagem_no_trabalho' => false)
      { 'tipo' => t, 'severo' => severo, 'ao_ar_livre' => ar_livre, 'coberto' => coberto }
    end
  end
end
