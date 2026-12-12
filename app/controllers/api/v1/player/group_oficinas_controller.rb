# frozen_string_literal: true

# As OFICINAS da vila da coluna (R7, 20/10; `roteiro-dos-dias.md` §13): o depósito (deixar e retirar itens dentro da vila), as
# encomendas aos artesãos, o canteiro da horta (cavar e colher) e o minério dos veios de ferro. A regra mora em
# `Sobreviventes::Oficinas`; o lote do dia corre pela agenda (`lote_do_oficio`). Pôr a carpintaria, a forja e o varal é o
# `acampamento/colocar` de sempre. O mapa é o do `battle_map_id` ou, sem ele, o que tem a vila da coluna.
class Api::V1::Player::GroupOficinasController < ApplicationController
  include DonoDaVila

  LIMITE_POR_LEITURA = 50

  before_action :authorize_request
  before_action :set_dono
  before_action :set_vila
  before_action :set_mundo
  before_action :set_sobrevivente
  before_action :alcanca_o_mundo
  before_action :set_mapa
  # (doc 28, MW2) as outras contas do servidor veem a mudança
  after_action(only: [:deposita, :retira, :encomenda, :canteiro, :colhe, :extrai]) { publica_a_mudanca('oficinas') }

  rescue_from Sobreviventes::Coleta::Recusa do |e|
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  # GET /player/servidores/:servidor_id/vila/oficinas → { oficinas: { deposito, artesaos, oficinas, canteiros, veios, lote } };
  # `oficinas: null` sem a vila da coluna
  def show
    render json: { oficinas: Sobreviventes::Oficinas.para_api(@mapa, minuto: @minuto) }, status: :ok
  end

  # POST …/vila/oficinas/deposita { itens: { api_index => n } } → { deposito, inventario }; 422 fora da vila
  def deposita
    feito = Sobreviventes::Oficinas.deposita!(@sobrevivente, mapa: @mapa, itens: params.require(:itens))
    render json: feito.merge(inventario: inventario), status: :ok
  end

  # POST …/vila/oficinas/retira { itens: { api_index => n } } → { deposito, inventario }
  def retira
    feito = Sobreviventes::Oficinas.retira!(@sobrevivente, mapa: @mapa, itens: params.require(:itens))
    render json: feito.merge(inventario: inventario), status: :ok
  end

  # POST …/vila/oficinas/encomenda { npc, produto?, col?, lin?, rumo? } → { encomendas }; `produto` vazio cancela. O Tomé pede o
  # lugar da obra (col, lin, rumo).
  def encomenda
    feito = Sobreviventes::Oficinas.encomenda!(
      @sobrevivente, mapa: @mapa, npc: params.require(:npc), produto: params[:produto].presence,
                     col: inteiro(:col, nulo: true), lin: inteiro(:lin, nulo: true), rumo: params[:rumo].presence, minuto: @minuto
    )
    render json: feito, status: :ok
  end

  # POST …/vila/oficinas/canteiro { col, lin } → 201 { canteiro, bloco, inventario }; a pá cava, perto da água, dentro da vila
  def canteiro
    feito = Sobreviventes::Oficinas.cava_canteiro!(@sobrevivente, mapa: @mapa, col: inteiro(:col), lin: inteiro(:lin),
                                                                  minuto: @minuto, mundo: @mundo, ator: @current_user)
    render json: feito.merge(inventario: inventario), status: :created
  end

  # POST …/vila/oficinas/colhe { col, lin } → { colheu, bloco, inventario }
  def colhe
    feito = Sobreviventes::Oficinas.colhe!(@sobrevivente, mapa: @mapa, col: inteiro(:col), lin: inteiro(:lin), minuto: @minuto,
                                                          ator: @current_user)
    render json: feito.merge(inventario: inventario), status: :ok
  end

  # POST …/vila/oficinas/extrai { bc, bl, objeto_id } → { extraiu, bloco, inventario }; a picareta tira minério do veio
  def extrai
    feito = Sobreviventes::Oficinas.extrai_minerio!(@sobrevivente, mapa: @mapa, bc: inteiro(:bc), bl: inteiro(:bl),
                                                                   objeto_id: params.require(:objeto_id), minuto: @minuto,
                                                                   mundo: @mundo, ator: @current_user)
    render json: feito.merge(inventario: inventario), status: :ok
  end

  # Só fora da produção — POST …/vila/dev/oficinas/lote_ja: o lote do dia começa e termina AGORA (sem esperar as 6h nem as 8 h)
  def dev_lote_ja
    feito = Sobreviventes::Oficinas.lote_ja!(@mundo, @mapa, @minuto)
    render json: feito.merge(oficinas: Sobreviventes::Oficinas.para_api(@mapa.reload, minuto: @minuto)), status: :ok
  end

  private

  def inventario
    Sobreviventes::Inventario.para_api(@sobrevivente.reload)
  end

  def inteiro(nome, nulo: false)
    return nil if nulo && params[nome].blank?

    texto = params.require(nome).to_s
    raise Sobreviventes::Coleta::Recusa, "#{nome} deve ser um inteiro a partir de 0" unless texto.match?(/\A\d+\z/)

    texto.to_i
  end

  def set_sobrevivente
    @sobrevivente = @vila.sobreviventes.find_by(user_id: @current_user.id)
    return if @sobrevivente

    render json: { errors: 'crie o sobrevivente primeiro' }, status: :unprocessable_entity
  end

  # o mapa pedido (404 fora do grupo/servidor) ou o que tem a vila da coluna; sem ele a leitura é nula e as ações dão 404
  def set_mapa
    if params[:battle_map_id].present?
      @mapa = mapas_em_blocos.find_by(id: params[:battle_map_id])
      render json: { errors: 'Not found' }, status: :not_found unless @mapa
    else
      @mapa = mapas_em_blocos.find_by("recursos ? 'vila_da_coluna'")
      render json: { errors: 'Not found' }, status: :not_found if @mapa.nil? && action_name != 'show'
    end
  end

  def alcanca_o_mundo
    @agora = Time.current
    Mundo::Avanca.call(@mundo, agora: @agora, limite: LIMITE_POR_LEITURA)
    @minuto = @mundo.reload.minuto_em(@agora)
    @sobrevivente.reload
  end
end
