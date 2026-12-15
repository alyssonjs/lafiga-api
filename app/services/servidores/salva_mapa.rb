# frozen_string_literal: true

module Servidores
  # Gravar o mapa do servidor (DD-138): o mesmo documento do `WorldEdits::Save` (as `alteracoes` e a `iluminacao`, até
  # 8 MB), um por servidor. Quem grava é o dono ou um participante; a `revision` velha (outra aba, outra conta) é recusada
  # sem sobrescrever. Gravado, o aviso vai às outras contas e abas (DD-148, `ServidorMapaChannel`): a revisão, quem gravou
  # e (15/12, M-12) o DELTA desde a revisão de antes (`de`), quando cabe: quem está nela aplica sem reler o documento.
  module SalvaMapa
    module_function

    def call(servidor:, revision:, document:, por: nil)
      raise WorldEdits::Save::Invalid, 'Documento do mapa inválido ou maior que 8 MB.' unless WorldEdits::Save.documento_valido?(document)

      antes = nil
      mapa = ServidorMapa.transaction do
        # serializa também a primeira gravação do servidor
        servidor.lock!
        mapa = ServidorMapa.find_or_initialize_by(servidor_id: servidor.id)
        raise WorldEdits::Save::Conflict unless mapa.revision == revision

        antes = mapa.persisted? ? mapa.document : nil
        mapa.document = document
        mapa.revision += 1
        mapa.save!
        mapa
      end
      avisa(servidor, mapa, por, antes)
      mapa
    end

    def avisa(servidor, mapa, por, antes = nil)
      payload = { revision: mapa.revision }
      delta = antes && DeltaDoMapa.call(antes, mapa.document)
      payload.merge!(de: mapa.revision - 1, delta: delta) if delta
      ActionCable.server.broadcast(ServidorMapaChannel.stream_name(servidor), {
        event: 'mapa_mudou', payload: payload, actor_id: por&.id, ts: (Time.current.to_f * 1000).to_i,
      })
    rescue StandardError => e
      # o mapa já está gravado: sem o aviso, as outras contas o pegam ao reconectar ou na próxima gravação
      Rails.logger.warn("[servidor_mapa] aviso falhou: #{e.class}: #{e.message}")
    end
  end
end
