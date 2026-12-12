# frozen_string_literal: true

module Sobreviventes
  # O RASTRO DA CAÇA (doc 52 §4 e §9.3, a C2), a mesma conta do front (`jogo/regras/rastro.ts`); os dois passam pelos
  # `config/mundo/caca_casos.json` (chaves `trilha` e `rastro`). A trilha: em cada hora acordado o bicho sai do abrigo (o
  # candidato do território) até um ponto sorteado e volta, pela reta de Bresenham; o que hiberna ou dorme não deixa pegada.
  # A CD: o chão + a idade + o sangue, a chuva, a folha seca e a noite sem luz; a neve apaga a pegada anterior a ela.
  module Rastro
    module_function

    CONFIG = Caca::CONFIG.fetch('rastro').freeze
    CD_DO_CHAO = CONFIG.fetch('cd').freeze
    CHAO = CONFIG.fetch('chao').freeze

    # a reta de Bresenham (inteira, err = dx - dy), com as duas pontas
    def reta(c0, l0, c1, l1)
      dx = (c1 - c0).abs
      dy = (l1 - l0).abs
      sx = c0 < c1 ? 1 : -1
      sy = l0 < l1 ? 1 : -1
      err = dx - dy
      c = c0
      l = l0
      r = []
      loop do
        r << [c, l]
        break if c == c1 && l == l1

        e2 = 2 * err
        if e2 > -dy
          err -= dy
          c += sx
        end
        if e2 < dx
          err += dx
          l += sy
        end
      end
      r
    end

    # as pegadas do bicho do território (gx, gy) nas últimas `horas` horas até o `minuto`, da mais fresca à mais velha
    def trilha(especie, gx, gy, semente, minuto, horas)
      raio = Caca.especie(especie).dig('territorio', 'raio_cel')
      abrigo = PopulacaoDaFauna.candidato(especie, gx, gy, semente)
      lado = 2 * raio + 1
      achadas = {}
      ((minuto - horas * 60).div(60)..minuto.div(60)).each do |h|
        next unless PopulacaoDaFauna.populacao(especie, gx, gy, semente, h * 60)['acordado']

        dx = (PopulacaoDaFauna.sorteio("rastro:#{especie}:x:#{h}", gx, gy, semente) * lado).floor - raio
        dy = (PopulacaoDaFauna.sorteio("rastro:#{especie}:y:#{h}", gx, gy, semente) * lado).floor - raio
        next if dx.zero? && dy.zero?

        ponto = [abrigo[0] + dx, abrigo[1] + dy]
        [[h * 60, abrigo, ponto], [h * 60 + 30, ponto, abrigo]].each do |t0, de, ate|
          cel = reta(de[0], de[1], ate[0], ate[1])
          n = cel.size - 1
          (0..n).each do |k|
            t = t0 + (30 * k).div(n)
            idade = minuto - t
            next if t > minuto || idade > horas * 60

            a, b = k.zero? ? [cel[0], cel[1]] : [cel[k - 1], cel[k]]
            antes = achadas[cel[k]]
            next if antes && idade > antes['idadeMin']

            achadas[cel[k]] = { 'col' => cel[k][0], 'lin' => cel[k][1], 'idadeMin' => idade, 'dc' => b[0] - a[0], 'dl' => b[1] - a[1] }
          end
        end
      end
      achadas.values.sort_by { |p| [p['idadeMin'], p['lin'], p['col']] }
    end

    # a classe do chão (nil = não guarda pegada, como a água funda)
    def classe_do_chao(chao)
      CHAO[chao.to_s]
    end

    # a CD de achar a pegada (nil = a pegada não existe mais ou o chão não a guarda)
    def cd(chao:, idade_min:, sangue: false, clima: 'firme', desde_o_clima_min: nil, noite: false, luz: false, zona: nil, estacao: nil)
      classe = classe_do_chao(chao)
      return nil unless classe

      mais_velha = !desde_o_clima_min.nil? && idade_min > desde_o_clima_min
      if clima == 'neve'
        return nil if mais_velha

        classe = 'mole' unless desde_o_clima_min.nil?
      end
      valor = CD_DO_CHAO.fetch(classe) + CONFIG.fetch('por_dia') * idade_min.div(1440)
      valor += CONFIG.fetch('sangue') if sangue
      valor += CONFIG.fetch('chuva') if clima == 'chuva' && mais_velha
      valor += CONFIG.fetch('folha_seca') if zona && CONFIG.fetch('folha_seca_zonas').include?(zona) && estacao == CONFIG.fetch('folha_seca_estacao')
      valor += CONFIG.fetch('noite_sem_luz') if noite && !luz
      valor > CONFIG.fetch('some_acima') ? nil : valor
    end
  end
end
