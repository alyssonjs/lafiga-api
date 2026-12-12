# frozen_string_literal: true

## ServidorEventosChannel
##
## OS EVENTOS DO MUNDO (doc 28, MW1): o que mudou no servidor e todos precisam ver. O cliente assina
##
##   { channel: 'ServidorEventosChannel', servidor_id: <id>, token: '<jwt>', mapa: 'mundo' | 'area:<id>' }
##
## e recebe primeiro o `snapshot` (a versão e o estado vivo, `Servidores::Eventos.snapshot`), depois cada `evento`
## (`{ v, tipo, dados, conta, comando, ts }`). Pulou um `v` → `perform('snapshot')` e o servidor manda de novo, só a ele.
## Nada se publica por aqui: quem publica é o servidor (`Servidores::Eventos.publica`, dos controllers que mudam o estado).
## Auth da presença: JWT + revogação, só membros; a recusa vai ao log como `subscription_rejected`.
class ServidorEventosChannel < ApplicationCable::Channel
  LIMITE_DO_SNAPSHOT_POR_MINUTO = 30

  def subscribed
    @current_user = authenticate_token(params[:token].to_s)
    servidor = @current_user && Servidor.find_by(id: params[:servidor_id])
    @mapa = ServidorPresencaChannel.mapa_de(params[:mapa])
    unless @mapa && servidor&.membro?(@current_user)
      trace_realtime(
        stage: 'subscription_rejected', domain: 'servidor_eventos', outcome: 'rejected',
        aggregate_type: 'servidor', aggregate_id: params[:servidor_id],
        error_class: @current_user ? (@mapa ? 'authorization_failed' : 'invalid_map') : 'authentication_failed'
      )
      reject and return
    end

    @servidor = servidor
    stream_from Servidores::Eventos.stream_name(servidor, @mapa)
    manda_snapshot
    trace_realtime(
      stage: 'subscription_confirmed', domain: 'servidor_eventos', outcome: 'succeeded',
      aggregate_type: 'servidor', aggregate_id: servidor.id
    )
  end

  def snapshot(_data = {})
    return unless @servidor && @current_user
    return unless SessionFeed::RateLimit.allow?(@current_user.id, "servidor-#{@servidor.id}", bucket: 'eventos-snapshot', limit: LIMITE_DO_SNAPSHOT_POR_MINUTO)

    manda_snapshot
  end

  private

  def manda_snapshot
    transmit({ event: 'snapshot', payload: Servidores::Eventos.snapshot(@servidor, @mapa).merge(eu: @current_user.id) })
  end

  def authenticate_token(token)
    return nil if token.blank?
    return nil if ValidateJwtToken.where(token: token).exists?

    payload = JsonWebToken.decode(token)
    User.find_by(id: payload[:user_id] || payload[:id])
  rescue ExceptionHandler::InvalidToken, JWT::DecodeError, StandardError
    nil
  end
end
