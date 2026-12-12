# frozen_string_literal: true

## SessionPresencaChannel
##
## Quem está ONLINE na sessão (09/12): os pontinhos verdes do mapa da sessão. O cliente assina
##
##   { channel: 'SessionPresencaChannel', schedule_id: <id ou api-<id>>, token: '<jwt>' }
##
## e manda `perform('estou', { personagem })` ao entrar e a cada ~20 s (o "ainda estou aqui"). Nada se grava: o canal só
## repassa o perfil de quem está, com o PAPEL derivado de quem está autenticado (`SessionFeed::Audience.sender_role`:
## `dm`, `player` = do grupo, `visitor` = observador), nunca do corpo. O personagem só vale se for uma ficha da conta no
## grupo da sessão; sem ele, a primeira ficha dela no grupo.
##
## Eventos: `eu` (só para quem assinou), `entrou` (os outros respondem com `estou`, para quem chegou vê-los na hora),
## `presente` (o perfil) e `saiu`. Quem some sem o `saiu` (a aba morta) cai do lado do cliente pelo tempo do último `presente`.
class SessionPresencaChannel < ApplicationCable::Channel
  LIMITE_POR_MINUTO = 30
  BYTES_DO_NOME = 60

  def self.stream_name_for(schedule_id)
    "session_presenca_#{schedule_id}"
  end

  def subscribed
    @current_user = authenticate_token(params[:token].to_s)
    schedule = @current_user && find_schedule_from_params
    unless schedule
      trace_realtime(
        stage: 'subscription_rejected', domain: 'session_presenca', outcome: 'rejected',
        aggregate_type: 'schedule', aggregate_id: params[:schedule_id],
        error_class: @current_user ? 'aggregate_not_found' : 'authentication_failed'
      )
      reject and return
    end

    @schedule = schedule
    @papel = SessionFeed::Audience.sender_role(schedule, @current_user)
    @fichas = fichas_da_conta(schedule, @current_user)
    @personagem = @papel == 'player' ? @fichas.first : nil
    stream_from self.class.stream_name_for(schedule.id)
    transmit({ event: 'eu', payload: { user_id: @current_user.id } })
    ActionCable.server.broadcast(self.class.stream_name_for(schedule.id), envelope('entrou', perfil))
    trace_realtime(
      stage: 'subscription_confirmed', domain: 'session_presenca', outcome: 'succeeded',
      aggregate_type: 'schedule', aggregate_id: schedule.id
    )
  end

  def unsubscribed
    return unless @schedule && @current_user

    ActionCable.server.broadcast(self.class.stream_name_for(@schedule.id), envelope('saiu', { user_id: @current_user.id }))
  end

  def estou(data)
    return unless @schedule && @current_user
    return unless SessionFeed::RateLimit.allow?(@current_user.id, @schedule.id, bucket: 'presenca', limit: LIMITE_POR_MINUTO)

    pedido = data.is_a?(Hash) ? data['personagem'].to_s.strip : ''
    @personagem = pedido if @papel == 'player' && pedido.present? && @fichas.include?(pedido)
    ActionCable.server.broadcast(self.class.stream_name_for(@schedule.id), envelope('presente', perfil))
  end

  private

  def perfil
    {
      user_id: @current_user.id,
      nome: (@current_user.name.presence || @current_user.username.presence || 'Jogador').to_s[0, BYTES_DO_NOME],
      personagem: @personagem&.to_s&.[](0, BYTES_DO_NOME),
      papel: @papel,
    }
  end

  def envelope(evento, payload)
    { event: evento, payload: payload, emitted_at: Time.current.iso8601 }
  end

  def fichas_da_conta(schedule, user)
    group = schedule.group
    return [] unless group

    group.characters.where(user_id: user.id).order(:id).pluck(:name).compact
  rescue StandardError
    []
  end

  def find_schedule_from_params
    raw = params[:schedule_id]
    sid = raw.is_a?(String) && raw.match?(/\Aapi-\d+\z/i) ? raw.sub(/\Aapi-/i, '') : raw
    Schedule.find_by(id: sid)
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
