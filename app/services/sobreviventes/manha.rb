# frozen_string_literal: true

module Sobreviventes
  # Lê a virada já processada e os eventos da noite; não refaz nenhuma cobrança.
  module Manha
    module_function

    def para_api(sobrevivente, agora: Time.current)
      vila = sobrevivente.vila
      mundo = vila.mundo
      minuto = mundo.minuto_em(agora)
      dia = minuto.div(Mundo::Relogio::MINUTOS_NO_DIA)
      inicio = dia * Mundo::Relogio::MINUTOS_NO_DIA
      return nil if minuto < inicio + Sobreviventes::Necessidades::MINUTO_DA_VIRADA

      virada = mundo.eventos.find_by(chave: Mundo::Agenda::ViradaDoDia.chave(vila.id, dia))
      resultado = virada&.resultado&.dig('sobreviventes', sobrevivente.id.to_s)
      return nil unless resultado

      noite = (inicio - 360)...(inicio + 360)
      horas = mundo.eventos.where(tipo: 'hora_gelada', minuto: (inicio - 360)...(inicio + 240))
                   .where.not(processado_em: nil).order(:minuto).filter_map do |evento|
        conta = evento.resultado&.dig('sobreviventes', sobrevivente.id.to_s)
        next unless conta && conta['cobra'] && conta['faixa'] == 'gelada'

        { minuto: evento.minuto, teste: conta['teste'], exaustao: conta['exaustao'] }
      end
      chuva = chuva_da_noite(vila, mundo, dia, noite)
      fogo = fogueira(sobrevivente, mundo, noite, minuto)
      sono = if resultado['descansou'] && resultado['deitado_em']
               { minutos: virada.minuto - resultado['deitado_em'], exaustao_antes: resultado['exaustao_antes'],
                 exaustao: resultado['exaustao'] }
             end
      {
        dia: dia, primeira_noite: resultado['primeira'] == true, vista: sobrevivente.manha_vista_dia == dia,
        abre: minuto >= inicio + 360 && minuto < inicio + Mundo::Relogio::MINUTOS_NO_DIA + 240 &&
          sobrevivente.manha_vista_dia != dia,
        virada: resultado.except('deitado_em'), horas_geladas: horas, fogueira: fogo, chuva: chuva,
        molhou: sobrevivente.molhado_ate.to_i > noite.begin, sono: sono, hoje: hoje(sobrevivente),
      }
    end

    def hoje(sobrevivente)
      { comida_g_hoje: sobrevivente.comida_g_hoje, racao_g: Necessidades::RACAO_G,
        agua_ml_hoje: sobrevivente.agua_ml_hoje, agua_ml: Necessidades::AGUA_ML }
    end

    def chuva_da_noite(vila, mundo, dia, janela)
      return nil unless vila.semente

      clima = Mundo::Agenda::Clima.do_dia(mundo, vila, dia - 1)
      ep = clima['episodios'].find { |e| e['chuva'] != 'nenhuma' && e['inicio'] < janela.end && e['fim'] > janela.begin }
      ep && { desde: ep['inicio'], ate: ep['fim'] }
    end

    def fogueira(sobrevivente, mundo, noite, minuto)
      posicao = sobrevivente.posicao || {}
      mapa = sobrevivente.vila.mapas_em_blocos.find_by(id: posicao['battle_map_id'])
      return nil unless mapa && posicao['col'] && posicao['lin']

      pecas = mapa.mapa_blocos.flat_map(&:objetos).select { |o| o['peca'] == Termica::FOGUEIRA_PECA }
      peca = pecas.min_by { |o| (o['col'] - posicao['col'])**2 + (o['lin'] - posicao['lin'])**2 }
      return nil unless peca
      return { durou: true, sobra_min: Termica.restante(peca, minuto) } if Termica.acesa?(peca, minuto)

      apagou = mundo.eventos.where(tipo: 'fogueira_apaga', minuto: noite.begin...noite.end)
                     .where.not(processado_em: nil).order(minuto: :desc).find do |e|
        e.dados['battle_map_id'] == mapa.id && e.dados['objeto_id'] == peca['id'] && e.resultado&.dig('fim') == 'apagou'
      end
      apagou && { durou: false, apagou_no_minuto: apagou.minuto }
    end
  end
end
