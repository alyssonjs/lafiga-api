# frozen_string_literal: true

# Ensaio da matilha no mapa da vila e da onda da 1ª defesa (R5); as rotas só existem fora da produção.
class Api::V1::Player::GroupMatilhaController < ApplicationController
  include DonoDaVila

  before_action :authorize_request
  before_action :set_dono
  before_action :set_vila
  before_action :set_mundo
  before_action :set_mapa

  rescue_from Sobreviventes::Caca::Recusa do |e|
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  def soltar
    lobos = Sobreviventes::Matilha.solta!(@mapa, col: inteiro(:col), lin: inteiro(:lin), agora: Time.current)
    render json: { lobos: lobos }, status: :ok
  end

  def tique
    lobos = Sobreviventes::Matilha.tique_no_mapa!(@mapa, agora: Time.current, forcar: true)
    render json: { lobos: lobos }, status: :ok
  end

  # força a onda da 1ª defesa AGORA (sem a hora nem a paliçada) → { defesa:, onda: }
  def onda
    onda = Sobreviventes::Defesa.forca!(@mapa, agora: Time.current)
    render json: { defesa: Sobreviventes::Defesa.para_api(@mapa.reload), onda: onda }, status: :ok
  end

  private

  def set_mapa
    @mapa = mapas_em_blocos.find_by(id: params[:battle_map_id])
    render json: { errors: 'Not found' }, status: :not_found unless @mapa
  end

  def inteiro(nome)
    texto = params.require(nome).to_s
    raise Sobreviventes::Caca::Recusa, "#{nome} deve ser um inteiro a partir de 0" unless texto.match?(/\A\d+\z/)

    texto.to_i
  end
end
