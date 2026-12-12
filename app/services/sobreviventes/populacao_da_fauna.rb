# frozen_string_literal: true

module Sobreviventes
  # A POPULAÇÃO DA FAUNA (doc 52 §3 e §3.1, a C1), a mesma conta do front (`jogo/regras/populacaoDaFauna.ts`); os dois
  # passam pelos `config/mundo/caca_casos.json`. O território: a grade de lado round(60/√densidade) da espécie, um candidato
  # por quadrado sorteado pelo `sorteio` do gerador (o `lpcSorteio.ts`, porte bit a bit), aceito se a zona dele estiver nas
  # `territorio.zonas`. A população no minuto do mundo: quantos, filhotes, hibernando, acordado, deitado, o humor e o corpo.
  module PopulacaoDaFauna
    module_function

    MASCARA = 0xffffffff
    DIAS_NA_ESTACAO = Mundo::Relogio::DIAS_NA_ESTACAO
    DIAS_NO_ANO = Mundo::Relogio::DIAS_NO_ANO
    MINUTOS_NO_DIA = Mundo::Relogio::MINUTOS_NO_DIA
    ESTACOES = Mundo::Relogio::ESTACOES

    def imul(a, b)
      ((a & MASCARA) * (b & MASCARA)) & MASCARA
    end

    def hash_do_nome(nome)
      nome.each_codepoint.reduce(0x811c9dc5) { |h, c| imul(h ^ c, 0x01000193) }
    end

    def mistura(h)
      h = imul(h ^ (h >> 16), 0x85ebca6b)
      h = imul(h ^ (h >> 13), 0xc2b2ae35)
      (h ^ (h >> 16)) & MASCARA
    end

    # o `sorteio(sistema, col, lin, semente)` do gerador: 0 ≤ x < 1
    def sorteio(sistema, col, lin, semente)
      h = mistura(hash_do_nome(sistema) ^ imul(semente, 0x9e3779b1))
      h = mistura(h ^ imul(col, 0x27d4eb2f))
      h = mistura(h ^ imul(lin, 0x165667b1))
      h / 4_294_967_296.0
    end

    def entre(sistema, gx, gy, semente, de, ate)
      de + (sorteio(sistema, gx, gy, semente) * (ate - de + 1)).floor
    end

    def com_territorio
      Caca::ESPECIES.select { |_, regra| regra['territorio'] }
    end

    def lado(especie)
      (60 / Math.sqrt(Caca.especie(especie).fetch('densidade', 1))).round
    end

    def candidato(especie, gx, gy, semente)
      l = lado(especie)
      [gx * l + (sorteio("fauna:#{especie}:c", gx, gy, semente) * l).floor,
       gy * l + (sorteio("fauna:#{especie}:l", gx, gy, semente) * l).floor]
    end

    # quantos o território pode ter de uma vez (o bando máximo × o maior fator do ano): o que se semeia
    def capacidade(especie)
      regra = Caca.especie(especie)
      fatores = [1] + regra.fetch('estacao', {}).values.map { |e| e.fetch('fator', 1) }
      (regra.dig('bando', 'max').to_i.clamp(1, nil) * fatores.max).ceil
    end

    def momento(minuto)
      m = [minuto.to_i, 0].max
      do_ano = (m / MINUTOS_NO_DIA) % DIAS_NO_ANO
      { estacao: ESTACOES[do_ano / DIAS_NA_ESTACAO], dia_da_estacao: (do_ano % DIAS_NA_ESTACAO) + 1, hora: (m % MINUTOS_NO_DIA) / 60.0 }
    end

    def populacao(especie, gx, gy, semente, minuto)
      regra = Caca.especie(especie)
      agora = momento(minuto)
      e = regra.fetch('estacao', {}).fetch(agora[:estacao], {})
      dia = agora[:dia_da_estacao]
      bando = entre("fauna:#{especie}:bando", gx, gy, semente, regra.dig('bando', 'min') || 1, regra.dig('bando', 'max') || 1)
      hibernando = e['hiberna'] == true
      hibernando = true if e['sai'] && dia < e['sai']
      hibernando = true if e['recolhe'] && dia >= e['recolhe']
      hibernando = true if e['acorda']&.size == 2 && dia < entre("fauna:#{especie}:acorda", gx, gy, semente, *e['acorda'])
      horas = Caca::HORAS.fetch(regra.fetch('atividade')) + (e['tambem_de_dia'] ? Caca::HORAS.fetch('diurno') : [])
      acordado = !hibernando && horas.any? { |de, ate| agora[:hora] >= de && agora[:hora] < ate }
      filhotes = e['filhotes']&.size == 2 ? entre("fauna:#{especie}:filhotes", gx, gy, semente, *e['filhotes']) : 0
      {
        'quantos' => [(bando * e.fetch('fator', 1)).round, 1].max, 'filhotes' => filhotes, 'hibernando' => hibernando,
        'acordado' => acordado, 'deitado' => !acordado && !hibernando,
        'temperamento' => e['temperamento'] || Caca.temperamento(regra),
        'alerta_cel' => regra['alerta_cel'].to_i + e.fetch('alerta_mais', 0), 'carne' => e.fetch('carne', 1), 'banha' => e.fetch('banha', 1),
      }
    end

    # o bicho do bloco à vista: o do território só se o índice cabe no `quantos` e não hiberna; o do anel e o lobo sempre
    def a_vista?(bicho, semente, minuto)
      t = bicho['territorio']
      return true unless t.is_a?(Array) && t.size == 2 && Caca::ESPECIES.key?(bicho['especie'])

      p = populacao(bicho['especie'], t[0], t[1], semente, minuto)
      !p['hibernando'] && bicho['indice'].to_i < p['quantos']
    end

    # o humor e o alerta do bicho agora (o do anel: os da ficha, com a estação no território (0, 0))
    def humor(bicho, semente, minuto)
      t = bicho['territorio']
      gx, gy = t.is_a?(Array) && t.size == 2 ? t : [0, 0]
      populacao(bicho['especie'], gx, gy, semente, minuto).slice('temperamento', 'alerta_cel')
    end

    # o minuto em que o bicho volta: o `repovoa_min` × o fator da estação; no inverno, o primeiro minuto da primavera seguinte
    def volta_em(regra, minuto)
      fator = Caca::REPOVOA_POR_ESTACAO.fetch(momento(minuto)[:estacao])
      return minuto + (regra.fetch('repovoa_min') * fator).round if fator

      ano = minuto / (DIAS_NO_ANO * MINUTOS_NO_DIA)
      ((ano + 1) * DIAS_NO_ANO * MINUTOS_NO_DIA) + regra.fetch('repovoa_min')
    end
  end
end
