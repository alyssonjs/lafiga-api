# frozen_string_literal: true

# O MAPA do servidor (DD-138): a semente e as edições do `/jogo/mundo`, um só para todas as contas do servidor. Quem não
# está no servidor recebe 404, como nas rotas da vila.
class Api::V1::Player::ServidorMapasController < ApplicationController
  before_action :authorize_request
  before_action :set_servidor

  def show
    render json: { servidor: @servidor.para_api(@current_user), mapa: @servidor.mapa&.para_api }
  end

  def update
    raw = params.require(:mapa)
    document = raw.require(:document)
    raise WorldEdits::Save::Invalid, 'Documento inválido.' unless document.is_a?(ActionController::Parameters)

    mapa = Servidores::SalvaMapa.call(servidor: @servidor, revision: Integer(raw.fetch(:revision).to_s, 10),
      document: document.to_unsafe_h, por: @current_user)
    render json: { servidor: @servidor.para_api(@current_user), mapa: mapa.para_api }
  rescue WorldEdits::Save::Conflict
    render json: { errors: 'Outra pessoa ou outra aba alterou este mapa. Recarregue e escolha qual versão manter.', conflict: true },
      status: :conflict
  rescue WorldEdits::Save::Invalid, ArgumentError, ActionController::ParameterMissing => e
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  private

  def set_servidor
    @servidor = Servidor.find_by(id: params[:servidor_id])
    render json: { errors: 'Not found' }, status: :not_found unless @servidor&.membro?(@current_user)
  end
end
