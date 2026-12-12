# frozen_string_literal: true

# OS SERVIDORES do jogo (DD-138): os da conta (os dela e os em que entrou), criar um e entrar pelo código.
class Api::V1::Player::ServidoresController < ApplicationController
  # a semente do `/jogo/mundo` sem `?semente=`
  SEMENTE_PADRAO = 1

  before_action :authorize_request

  def index
    ids = ServidorParticipante.where(user_id: @current_user.id).select(:servidor_id)
    servidores = Servidor.where(user_id: @current_user.id).or(Servidor.where(id: ids)).includes(:dono, :mundo).order(:id)
    # os da conta primeiro, o mais novo antes (o "Continuar" abre o primeiro)
    servidores = servidores.sort_by { |s| [s.user_id == @current_user.id ? 0 : 1, -s.id] }
    render json: { servidores: servidores.map { |s| s.para_api(@current_user) } }
  end

  # POST { servidor: { semente?, nome?, novo? } }: sem `novo`, o que a conta já tem (200); com `novo`, outro mundo (201)
  def create
    dados = params.fetch(:servidor, {})
    semente = dados[:semente].nil? ? SEMENTE_PADRAO : Integer(dados[:semente].to_s, 10)
    servidor, criado = Servidores::Cria.call(user: @current_user, semente: semente, nome: dados[:nome],
                                               novo: ActiveModel::Type::Boolean.new.cast(dados[:novo]) == true)
    render json: { servidor: servidor.para_api(@current_user) }, status: criado ? :created : :ok
  rescue ArgumentError
    render json: { errors: 'Semente inválida.' }, status: :unprocessable_entity
  rescue ActiveRecord::RecordInvalid => e
    render json: { errors: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
  end

  def entrar
    servidor, entrou, erro = Servidores::Entra.call(user: @current_user, codigo: params[:codigo])
    case erro
    when :nao_existe then render json: { errors: 'Nenhum servidor com esse código.' }, status: :not_found
    when :cheio then render json: { errors: "O servidor está cheio (#{Servidor::LIMITE_DE_CONTAS} contas)." }, status: :unprocessable_entity
    else render json: { servidor: servidor.para_api(@current_user) }, status: entrou ? :created : :ok
    end
  end
end
