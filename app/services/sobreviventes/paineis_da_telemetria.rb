# frozen_string_literal: true

module Sobreviventes
  # As cinco medidas automáticas do playtest; a pergunta da manhã é feita fora do jogo.
  module PaineisDaTelemetria
    module_function

    # P14 (a bancada) e P15 (a ferramenta) são do 2º dia (DD-186)
    PASSOS = (0..15).map { |n| format('P%02d', n) }.freeze

    def call(vila)
      linhas = VilaTelemetria.where(vila_id: vila.id).order(:criado_em).to_a
      manhas = linhas.select { |e| e.evento == 'tut_manha' }
      fechados = linhas.select { |e| e.evento == 'tut_passo_fechou' }
      saidas = linhas.select { |e| e.evento == 'tut_saiu' }
      tempos = fechados.group_by { |e| prefixo(e.passo) }
      funil = PASSOS.to_h do |passo|
        [passo, { chegaram: linhas.select { |e| e.evento == 'tut_passo_abriu' && prefixo(e.passo) == passo }
                                .map(&:sobrevivente_id).uniq.size,
                  fecharam: fechados.select { |e| prefixo(e.passo) == passo }.map(&:sobrevivente_id).uniq.size,
                  abandonaram: saidas.select { |e| prefixo(e.passo) == passo }.map(&:sobrevivente_id).uniq.size }]
      end
      fogo = manhas.filter_map { |e| e.dados['minutos_ate_fogo'] if e.dados['minutos_ate_fogo'].is_a?(Numeric) }
      sobreviventes = vila.sobreviventes.index_by(&:id)
      grupo = manhas.group_by { |e| [1, 2, 5].include?(e.online) ? e.online : 'outros' }
      mundo = vila.mundo
      tardia = manhas.group_by do |e|
        s = sobreviventes[e.sobrevivente_id]
        chegada_ms = s && (s.tutorial || {})['chegada_ms']
        chegada = s && mundo.minuto_em(chegada_ms ? Mundo::Relogio.hora_em_ms(chegada_ms) : s.created_at)
        chegada && chegada % Mundo::Relogio::MINUTOS_NO_DIA >= 19 * 60 ? 'depois_das_19h' : 'ate_as_19h'
      end
      {
        funil: funil,
        minutos_ate_fogo: { amostras: fogo.size, mediana: percentil(fogo, 0.5), ate_10: fogo.count { |n| n <= 10 } },
        sobrevivencia: { por_tamanho: grupo.transform_values { |lista| vivos(lista) },
                         por_chegada: tardia.transform_values { |lista| vivos(lista) } },
        duracao_por_passo: PASSOS.to_h do |p|
          valores = (tempos[p] || []).filter_map { |e| e.dados['dur_s'] if e.dados['dur_s'].is_a?(Numeric) }
          [p, { amostras: valores.size, mediana_s: percentil(valores, 0.5), p90_s: percentil(valores, 0.9) }]
        end,
        agua_as_4h: { chegaram: manhas.size, com_3_l: manhas.count { |e| e.dados['agua_ml'].to_i >= 3000 } },
      }
    end

    def prefixo(passo)
      PASSOS.find { |p| passo.to_s.start_with?(p) }
    end

    def vivos(lista)
      { chegaram: lista.size, vivos: lista.count { |e| e.dados['vivo'] == true } }
    end

    def percentil(valores, parte)
      return nil if valores.empty?

      ordenados = valores.sort
      ordenados[[(ordenados.size * parte).ceil - 1, 0].max]
    end
  end
end
