# frozen_string_literal: true

# O CHÃO DO GERADOR no servidor (DD-153, `Servidores::Chao`): a página do dono lê as assinaturas e manda o terreno dos
# blocos que diferem. Só o dono (os outros membros, 403); quem não está no servidor recebe 404, como no mapa.
class Api::V1::Player::ServidorChaosController < ApplicationController
  before_action :authorize_request
  before_action :set_servidor
  before_action :so_o_dono

  # GET /api/v1/player/servidores/:servidor_id/chao → { chao: { battle_map_id, leva, assinaturas: { "bc,bl" => sha256 } } }
  def show
    render json: { chao: { battle_map_id: @mapa.id, leva: Servidores::Chao::LEVA, assinaturas: Servidores::Chao.assinaturas(@mapa) } }
  end

  # PUT /api/v1/player/servidores/:servidor_id/chao
  #   { versao_do_gerador, versao_dos_biomas, entrada: { col, lin }, blocos: [{ bc, bl, grades: { chao, zona, agua, via, colisao, nivel } }] }
  # → { chao: { gravados, iguais, semeados } } (semeados: os coletáveis que o servidor pôs, DD-154). As grades são texto em base64 conferido pelo `MapaBloco`.
  def update
    resultados, semeados = Servidores::Chao.grava!(
      @mapa, blocos_params, ator: @current_user, versoes: params.permit(:versao_do_gerador, :versao_dos_biomas).to_h,
                            entrada: params.permit(entrada: %i[col lin]).to_h['entrada'],
    )
    render json: { chao: { gravados: resultados.count(&:mudou), iguais: resultados.count { |r| !r.mudou }, semeados: semeados } }
  rescue Servidores::Chao::Invalido => e
    render json: { errors: e.message }, status: :unprocessable_entity
  rescue ActiveRecord::RecordInvalid => e
    render json: { errors: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
  end

  private

  def blocos_params
    params.permit(blocos: [:bc, :bl, { grades: MapaBloco::NOMES_DAS_GRADES }]).to_h['blocos']
  end

  def set_servidor
    @servidor = Servidor.find_by(id: params[:servidor_id])
    render json: { errors: 'Not found' }, status: :not_found unless @servidor&.membro?(@current_user)
  end

  def so_o_dono
    return render json: { errors: 'Só o dono do servidor manda o chão.' }, status: :forbidden unless @servidor.user_id == @current_user.id

    @mapa = @servidor.mapa_em_blocos || Servidores::Casca.call(@servidor)
  end
end
