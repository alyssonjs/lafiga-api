# frozen_string_literal: true

# O progresso, os relatos e a telemetria da primeira noite da vila.
class Api::V1::Player::GroupPrimeiraNoiteController < ApplicationController
  include DonoDaVila

  LIMITE_POR_LEITURA = 50

  before_action :authorize_request
  before_action :set_dono
  before_action :set_vila
  before_action :set_mundo
  before_action :set_sobrevivente
  before_action :alcanca_o_mundo

  rescue_from Sobreviventes::Tutorial::Recusa, Sobreviventes::Telemetria::Recusa do |e|
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  def tutorial
    progresso = Sobreviventes::Tutorial.atualiza!(@sobrevivente, {}, agora: @agora)
    posicao = @sobrevivente.posicao || {}
    mapa = mapas_em_blocos.find_by(id: posicao['battle_map_id'])
    guia = nil
    if mapa
      mapa.with_lock { Servidores::Recursos.semeia_o_guia!(mapa) }
      ponto = mapa.reload.recursos['guia']
      guia = { battle_map_id: mapa.id, col: ponto['col'], lin: ponto['lin'] } if ponto
    end
    # (doc 52 C5) a Amizade Animal vale para o GRUPO: o cliente relê isto a cada ~30 s e põe o "♥" nos mansos dos colegas
    amizade = Sobreviventes::MagiaDaCaca.amizade_do_grupo(@vila, @mundo.reload.minuto_em(@agora))
    render json: { tutorial: progresso, guia: guia, amizade_do_grupo: amizade }, status: :ok
  end

  # A vila da coluna (R2, DD-188): semeia sob demanda, como o guia, nos mapas cujos blocos já chegaram antes dela.
  def vila_da_coluna
    posicao = @sobrevivente.posicao || {}
    mapa = mapas_em_blocos.find_by(id: posicao['battle_map_id'])
    vila = nil
    if mapa
      mapa.with_lock { Servidores::Recursos.semeia_a_vila_da_coluna!(mapa) }
      dado = mapa.reload.recursos['vila_da_coluna']
      vila = dado.merge('battle_map_id' => mapa.id) if dado
    end
    render json: { vila_da_coluna: vila }, status: :ok
  end

  def atualiza_tutorial
    entrada = params.require(:tutorial).permit(:modo, :tom, :aberto, :fechado_minuto, :pulou_em,
                                                feitos: [], conquistas: [], aceitas: [], contadores: {}).to_h
    progresso = Sobreviventes::Tutorial.atualiza!(@sobrevivente, entrada, agora: @agora)
    render json: { tutorial: progresso }, status: :ok
  end

  def entrega
    Sobreviventes::CatalogoDaColeta.garante!
    resultado = Sobreviventes::Tutorial.entrega!(@sobrevivente, params.require(:quest).to_s)
    render json: resultado, status: :ok
  end

  def telemetria
    lista = params[:eventos]
    raise Sobreviventes::Telemetria::Recusa, 'envie de 1 a 50 eventos' unless lista.is_a?(Array)

    eventos = lista.map do |e|
      raise Sobreviventes::Telemetria::Recusa, 'evento inválido' unless e.is_a?(ActionController::Parameters)

      e.permit(:evento, :passo, :minuto, dados: Sobreviventes::Telemetria::CAMPOS).to_h
    end
    render json: { gravados: Sobreviventes::Telemetria.grava!(@sobrevivente, eventos, agora: @agora) }, status: :ok
  end

  def manha
    render json: { manha: Sobreviventes::Manha.para_api(@sobrevivente, agora: @agora) }, status: :ok
  end

  def manha_vista
    dia = inteiro(:dia)
    resumo = Sobreviventes::Manha.para_api(@sobrevivente, agora: @agora)
    raise Sobreviventes::Tutorial::Recusa, 'não há manhã deste dia' unless resumo && resumo[:dia] == dia

    @sobrevivente.update!(manha_vista_dia: dia)
    render json: { ok: true }, status: :ok
  end

  def ausencia
    render json: { ausencia: Sobreviventes::Ausencia.para_api(@sobrevivente, agora: @agora) }, status: :ok
  end

  def ausencia_vista
    falta = @sobrevivente.ultima_ausencia
    raise Sobreviventes::Tutorial::Recusa, 'não há ausência para marcar' unless falta.is_a?(Hash) && falta['desde_ms']

    @sobrevivente.update!(ultima_ausencia: falta.merge('vista' => true))
    render json: { ok: true }, status: :ok
  end

  private

  def inteiro(nome)
    valor = params[nome].to_s
    raise Sobreviventes::Tutorial::Recusa, "#{nome} deve ser um inteiro" unless valor.match?(/\A\d+\z/)

    valor.to_i
  end

  def set_sobrevivente
    @sobrevivente = @vila.sobreviventes.find_by(user_id: @current_user.id)
    render json: { errors: 'crie o sobrevivente primeiro' }, status: :unprocessable_entity unless @sobrevivente
  end

  def alcanca_o_mundo
    @agora = Time.current
    Mundo::Avanca.call(@mundo, agora: @agora, limite: LIMITE_POR_LEITURA)
    @sobrevivente.reload
  end
end
