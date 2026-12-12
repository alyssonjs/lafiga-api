# frozen_string_literal: true

## ServidorMapaChannel
##
## O mapa do servidor (DD-138) AO VIVO entre as contas (DD-148). O cliente assina
##
##   { channel: 'ServidorMapaChannel', servidor_id: <id>, token: '<jwt>' }
##
## Auth: o mesmo do MapChannel (JWT em params[:token] + ValidateJwtToken para a revogação); só o dono e os participantes
## (`Servidor#membro?`). O aviso (`Servidores::SalvaMapa`) leva só a revisão nova e quem gravou: o documento (até 8 MB)
## o cliente relê pelo GET, que confere o membro de novo.
class ServidorMapaChannel < ApplicationCable::Channel
  def self.stream_name(servidor_or_id)
    id = servidor_or_id.respond_to?(:id) ? servidor_or_id.id : servidor_or_id
    "servidor_mapa_#{id}"
  end

  def subscribed
    @current_user = authenticate_token(params[:token].to_s)
    servidor = @current_user && Servidor.find_by(id: params[:servidor_id])
    unless servidor&.membro?(@current_user)
      trace_realtime(
        stage: 'subscription_rejected', domain: 'servidor_mapa', outcome: 'rejected',
        aggregate_type: 'servidor', aggregate_id: params[:servidor_id],
        error_class: @current_user ? 'authorization_failed' : 'authentication_failed'
      )
      reject and return
    end

    @servidor = servidor
    stream_from self.class.stream_name(servidor)
    trace_realtime(
      stage: 'subscription_confirmed', domain: 'servidor_mapa', outcome: 'succeeded',
      aggregate_type: 'servidor', aggregate_id: servidor.id
    )
  end

  def unsubscribed
    trace_realtime(
      stage: 'subscription_removed', domain: 'servidor_mapa', outcome: 'succeeded',
      aggregate_type: 'servidor', aggregate_id: @servidor&.id || params[:servidor_id]
    )
  end

  private

  def authenticate_token(token)
    return nil if token.blank?
    return nil if ValidateJwtToken.where(token: token).exists?

    payload = JsonWebToken.decode(token)
    User.find_by(id: payload[:user_id] || payload[:id])
  rescue ExceptionHandler::InvalidToken, JWT::DecodeError, StandardError
    nil
  end
end
