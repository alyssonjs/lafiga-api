# frozen_string_literal: true

# O DONO DA VILA pela rota (o resto do DD-138): as mesmas ações da vila valem em `groups/:group_id/vila/…` (o grupo
# antigo do VTT) e em `servidores/:servidor_id/vila/…` (o servidor do jogo). Fora do dono, 404, como antes.
#
# - `set_dono`: o grupo (`Group#member?`) ou o servidor (`Servidor#membro?`) em `@dono`;
# - `set_vila`: a vila dele, só para quem entrou (403);
# - `set_mundo`: o relógio dele (o servidor nasce com um; o grupo pode não ter, 422);
# - `mapas_em_blocos`: os mapas onde moram os coletáveis e as fogueiras (o do servidor é a casca dele, DD-150);
# - `publica_evento` (doc 28, MW1): o evento do mundo para as outras contas do servidor.
module DonoDaVila
  extend ActiveSupport::Concern
  # (doc 28, MW1) o `X-Comando` idempotente em todos os POSTs da vila
  include ComandoIdempotente

  private

  # (doc 28, MW1) avisa os outros do servidor (`ServidorEventosChannel`); no grupo antigo do VTT, nada
  def publica_evento(tipo, dados, mapa: 'mundo')
    return unless @dono.is_a?(Servidor)

    Servidores::Eventos.publica(@dono, tipo, dados, conta: @current_user, comando: comando_atual, mapa: mapa)
  end

  # (doc 28, MW2) o `after_action` das ações que mudam a vila: só quando deu certo, um evento `tipo` com a ação e onde foi
  # (o mapa, a célula, o morador). O cliente das outras contas relê a parte que mudou (`eventosAoVivo.ts#oQueReler`).
  def publica_a_mudanca(tipo)
    return unless response.successful?
    return if response.headers['X-Comando-Repetido'] # o mesmo comando outra vez: o evento já saiu

    dados = { acao: action_name, battle_map_id: @mapa&.id }
    %i[col lin bc bl npc].each { |k| dados[k] = params[k] if params[k].present? && params[k].to_s.size <= 40 }
    publica_evento(tipo, dados.compact)
  rescue ArgumentError => e
    Rails.logger.warn("[MW2] evento não publicado: #{e.message}")
  end

  def set_dono
    @dono = params[:servidor_id] ? Servidor.find_by(id: params[:servidor_id]) : Group.find_by(id: params[:group_id])
    membro = @dono.is_a?(Servidor) ? @dono.membro?(@current_user) : @dono&.member?(@current_user)
    render json: { errors: 'Not found' }, status: :not_found unless membro
  end

  def set_vila
    @vila = @dono.vila
    return if @vila&.participante?(@current_user)

    render json: { errors: 'entre na vila primeiro' }, status: :forbidden
  end

  def set_mundo
    @mundo = @dono.mundo
    return if @mundo

    render json: { errors: 'o grupo ainda não tem relógio' }, status: :unprocessable_entity
  end

  def mapas_em_blocos
    @dono.is_a?(Group) ? @dono.battle_maps.where(armazenamento: 'blocos') : BattleMap.where(servidor_id: @dono.id)
  end
end
