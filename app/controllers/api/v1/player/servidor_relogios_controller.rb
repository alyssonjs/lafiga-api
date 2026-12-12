# frozen_string_literal: true

# O RELÓGIO do servidor (DD-149): acertar o dia e a hora pela edição do mapa. Quem não está no servidor recebe 404, como no mapa.
class Api::V1::Player::ServidorRelogiosController < ApplicationController
  before_action :authorize_request
  before_action :set_servidor

  # PATCH /api/v1/player/servidores/:servidor_id/relogio  { relogio: { dia: 0..479, hora: 0..23, minuto?: 0..59 } }
  # → { servidor } (com o `relogio` novo: a âncora e o agora do servidor)
  def update
    dados = params.require(:relogio)
    Servidores::AcertaRelogio.call(servidor: @servidor, dia: inteiro(dados.require(:dia)), hora: inteiro(dados.require(:hora)),
      minuto: inteiro(dados.fetch(:minuto, 0)), por: @current_user)
    render json: { servidor: @servidor.reload.para_api(@current_user) }
  rescue Servidores::AcertaRelogio::Invalido, ArgumentError, ActionController::ParameterMissing => e
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  private

  def inteiro(valor)
    Integer(valor.to_s, 10)
  end

  def set_servidor
    @servidor = Servidor.find_by(id: params[:servidor_id])
    render json: { errors: 'Not found' }, status: :not_found unless @servidor&.membro?(@current_user)
  end
end
