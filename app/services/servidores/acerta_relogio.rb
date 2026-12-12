# frozen_string_literal: true

module Servidores
  # ACERTAR O RELÓGIO do servidor pela edição do mapa (DD-149): o dia do ano (0–479) e a hora (e o minuto) passam a valer
  # AGORA, no ano em que o mundo está; daí o relógio segue andando no mesmo fator (pausado, segue pausado). Quem acerta é
  # o dono ou um participante, como no mapa. Acertado, o aviso vai às outras contas e abas (`ServidorMapaChannel`) com a
  # âncora nova: elas não precisam reler nada.
  module AcertaRelogio
    module_function

    class Invalido < StandardError; end

    MINUTOS_NO_ANO = Mundo::Relogio::DIAS_NO_ANO * Mundo::Relogio::MINUTOS_NO_DIA

    def call(servidor:, dia:, hora:, minuto: 0, por: nil, agora: Time.current)
      valida!(dia, hora, minuto)
      mundo = Mundo.transaction do
        servidor.lock!
        mundo = servidor.mundo || servidor.build_mundo(epoca_em: agora, minuto_na_epoca: Mundo::MINUTO_INICIAL_DO_SERVIDOR, fator: Mundo::FATOR_PADRAO)
        ano = mundo.persisted? ? mundo.minuto_em(agora) / MINUTOS_NO_ANO : 0
        mundo.update!(
          epoca_em: agora,
          minuto_na_epoca: (ano * MINUTOS_NO_ANO) + (dia * Mundo::Relogio::MINUTOS_NO_DIA) + (hora * 60) + minuto,
          pausado_desde: mundo.pausado_desde && agora,
        )
        mundo
      end
      avisa(servidor, mundo, por)
      mundo
    end

    def valida!(dia, hora, minuto)
      raise Invalido, 'Dia inválido (0 a 479).' unless dia.is_a?(Integer) && dia.between?(0, Mundo::Relogio::DIAS_NO_ANO - 1)
      raise Invalido, 'Hora inválida (0 a 23).' unless hora.is_a?(Integer) && hora.between?(0, 23)
      raise Invalido, 'Minuto inválido (0 a 59).' unless minuto.is_a?(Integer) && minuto.between?(0, 59)
    end

    def avisa(servidor, mundo, por)
      ActionCable.server.broadcast(ServidorMapaChannel.stream_name(servidor), {
        event: 'relogio_mudou', payload: { ancora: mundo.para_api }, actor_id: por&.id, ts: (Time.current.to_f * 1000).to_i,
      })
    rescue StandardError => e
      # o relógio já está acertado: as outras contas o pegam na próxima leitura do servidor
      Rails.logger.warn("[servidor_relogio] aviso falhou: #{e.class}: #{e.message}")
    end
  end
end
