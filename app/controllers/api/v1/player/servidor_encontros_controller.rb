# frozen_string_literal: true

# O COMBATE COMPARTILHADO (doc 28, MW5): o encontro do servidor (`Servidores::Encontros`). Quem não está no servidor
# recebe 404, como no mapa e no relógio.
class Api::V1::Player::ServidorEncontrosController < ApplicationController
  before_action :authorize_request
  before_action :set_servidor

  # GET  /api/v1/player/servidores/:servidor_id/encontros/:id → { encontro }
  def show
    responde Servidores::Encontros.le!(@servidor, params[:id])
  end

  # POST .../encontros { battle_map_id, estado, mapa? ('mundo' | 'area:<id>', o stream dos eventos), caca? (o id do encontro da caça, C6.2f) } → 201 { encontro } (a conta é a anfitriã; a semente vem aqui)
  def create
    e = Servidores::Encontros.abre!(@servidor, @current_user, battle_map_id: params[:battle_map_id], estado: estado,
      mapa: params[:mapa].to_s, caca: params[:caca].presence&.to_s)
    responde e, :created
  end

  def entra
    responde Servidores::Encontros.entra!(@servidor, @current_user, params[:id])
  end

  # { v, estado, dados, eventos?, conjura_pendente? } (doc 56 Fase 2: o pedido da conjura que ficou sem resposta; se ela valeu,
  # 409 com { errors, conjura, encontro })
  def passo
    responde Servidores::Encontros.passo!(@servidor, @current_user, params[:id], v: params.require(:v), estado: estado,
      dados: params.require(:dados), eventos: params.fetch(:eventos, []).map(&:to_s),
      conjura_pendente: params[:conjura_pendente].presence)
  end

  # { intencao: { tipo, alvo?, ... } }
  def intencao
    dados = params.require(:intencao).permit!.to_h
    responde Servidores::Encontros.intencao!(@servidor, @current_user, params[:id], dados)
  end

  def pulso
    responde Servidores::Encontros.pulso!(@servidor, @current_user, params[:id])
  end

  def assume
    responde Servidores::Encontros.assume!(@servidor, @current_user, params[:id])
  end

  # doc 56 — { v, entrada, pedido?, livro? } (o retrato do motor do anfitrião, sem os dados; o recibo; o espaço a gastar no
  # livro do sobrevivente: { circulo?, pacto?, sheet_id? }) → { encontro, resolucao: { eventos, dados }, livro?, repetida? };
  # a semente e o contador são os do encontro, e o servidor APLICA no estado e sobe o `v` (Fase 2). 503 quando o núcleo não
  # está neste servidor (o anfitrião rola local).
  def conjura
    entrada = params.require(:entrada).permit!.to_h
    livro = params[:livro].respond_to?(:permit) ? params[:livro].permit(:circulo, :pacto, :sheet_id).to_h : nil
    r = Servidores::Encontros.conjura!(@servidor, @current_user, params[:id], v: params.require(:v), entrada: entrada,
      pedido: params[:pedido].presence, livro: livro)
    corpo = { encontro: Servidores::Encontros.para_api(r[:encontro]), resolucao: r[:resolucao] }
    corpo[:livro] = r[:livro] if r[:livro]
    corpo[:repetida] = true if r[:repetida]
    render json: corpo
  rescue Regras::Magias::Indisponivel => e
    render json: { errors: "núcleo das regras indisponível: #{e.message}" }, status: :service_unavailable
  rescue Regras::Magias::Erro => e
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  # { como, mortas: [] } → { encontro, mortas (conferidas), recusadas }
  def fim
    r = Servidores::Encontros.fim!(@servidor, @current_user, params[:id], como: params.require(:como),
      mortas: params.fetch(:mortas, []))
    render json: { encontro: Servidores::Encontros.para_api(r[:encontro]), mortas: r[:mortas], recusadas: r[:recusadas] }
  end

  private

  def responde(e, status = :ok)
    render json: { encontro: Servidores::Encontros.para_api(e) }, status: status
  end

  rescue_from Servidores::Encontros::Recusa do |e|
    render json: { errors: e.message }.merge(e.extra || {}), status: e.status
  end
  rescue_from ActionController::ParameterMissing, ArgumentError do |e|
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  # o estado do motor (CombatState) como Hash cru
  def estado
    bruto = params.require(:estado)
    bruto.respond_to?(:permit!) ? bruto.permit!.to_h : bruto
  end

  def set_servidor
    @servidor = Servidor.find_by(id: params[:servidor_id])
    render json: { errors: 'Not found' }, status: :not_found unless @servidor&.membro?(@current_user)
  end
end
