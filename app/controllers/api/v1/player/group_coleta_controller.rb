# frozen_string_literal: true

# A COLETA MANUAL e o CRAFTING PESSOAL do sobrevivente da conta na vila do grupo (L1.12, `sobrevivencia.md` §4.9, §4.10
# e §4.12): o que se fabrica e o inventário com a carga, coletar o que está no bloco, a água e fabricar. Sem tela ainda:
# o segurar da ação (`segurar_s`) é do cliente; o servidor coleta quando o pedido chega.
#
# Como as necessidades: alcança a agenda vencida antes de agir (a volta de um coletável que já devia ter voltado volta
# antes), pede que a conta participe da vila e tenha sobrevivente de pé, e a recusa da regra é 422 com a mensagem. O
# mapa é um dos mapas em blocos do grupo (404 fora dele). O catálogo da coleta se semeia sozinho se faltar.
class Api::V1::Player::GroupColetaController < ApplicationController
  include DonoDaVila

  # a mesma régua da leitura do mundo (`GroupMundosController::LIMITE_POR_LEITURA`)
  LIMITE_POR_LEITURA = 50

  before_action :authorize_request
  before_action :set_dono
  before_action :set_vila
  before_action :set_mundo
  before_action :set_sobrevivente
  before_action :garante_o_catalogo
  before_action :alcanca_o_mundo
  before_action :exige_de_pe, only: [:coletar, :agua, :fabricar, :cavar]
  before_action :set_mapa, only: [:coletar, :agua, :cavar, :por]
  before_action :set_mapa_para_fogueira, only: [:fabricar]
  # (doc 28, MW2) as outras contas do servidor veem a mudança
  after_action(only: [:cavar, :agua, :fabricar, :dar]) { publica_a_mudanca('coleta') }

  rescue_from Sobreviventes::Coleta::Recusa do |e|
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  rescue_from Sobreviventes::Patrulheiro::FichaNaoAchada do |e|
    render json: { errors: e.message }, status: :forbidden
  end

  # GET /player/groups/:group_id/vila/coleta → as receitas pessoais (o que falta de cada), o inventário e a fabricação em curso
  def show
    Sobreviventes::Inventario.estraga!(@sobrevivente, @minuto)
    inventario = Sobreviventes::Inventario.quantidades(@sobrevivente)
    receitas = CraftingRecipe.pessoais.includes(:result_item, ingredients: :ingredient_item).order(:id).map do |r|
      regra = Sobreviventes::CatalogoDaColeta.como_regra(r)
      conta = Sobreviventes::Coleta.fabrica(receita: regra, inventario: inventario)
      regra.merge('nome' => r.result_item.name, 'minutos' => Sobreviventes::Coleta.minutos(tempo_s: r.tempo_s, fator: @mundo.fator),
                  'pode' => conta['pode'], 'falta' => conta['falta'])
    end
    render json: {
      coleta: {
        receitas: receitas, fabricando: Sobreviventes::ColetaNoMundo.fabricando(@sobrevivente, @mundo),
        segurar_s: Sobreviventes::Coleta::SEGURAR_S, gole_ml: Sobreviventes::Coleta::GOLE_ML, minuto: @minuto,
      },
      inventario: inventario_para_api,
    }, status: :ok
  end

  # POST /player/groups/:group_id/vila/coleta/coletar { battle_map_id, bc, bl, objeto_id } (o coletável, ou a árvore e a pedra
  # com a ferramenta no inventário, DD-186). `sheet_id` (opcional, doc 52 C5): rola pela ficha do jogador; 403 se não for dela
  def coletar
    feito = Sobreviventes::ColetaNoMundo.coleta!(
      @sobrevivente, mapa: @mapa, bc: inteiro(:bc), bl: inteiro(:bl), objeto_id: params.require(:objeto_id),
                     minuto: @minuto, mundo: @mundo, ator: @current_user, ficha: ficha_do_patrulheiro,
    )
    # (doc 28, MW1) o primeiro evento do mundo: o coletável saiu do chão para todos (a tela aplica no MW2)
    publica_evento('coletado', { battle_map_id: @mapa.id, bc: inteiro(:bc), bl: inteiro(:bl), objeto_id: params[:objeto_id].to_s })
    render json: feito.merge(inventario: inventario_para_api), status: :ok
  end

  # POST /player/groups/:group_id/vila/coleta/agua { battle_map_id, col, lin, acao: beber | encher }
  def agua
    feito = Sobreviventes::ColetaNoMundo.agua!(@sobrevivente, mapa: @mapa, col: inteiro(:col), lin: inteiro(:lin),
                                                              acao: params[:acao])
    render json: { agua: feito.merge(agua_ml_hoje: @sobrevivente.reload.agua_ml_hoje), inventario: inventario_para_api },
           status: :ok
  end

  # POST /player/groups/:group_id/vila/coleta/cavar { battle_map_id, col, lin } → a pá tira terra ou areia do chão (DD-186)
  def cavar
    feito = Sobreviventes::ColetaNoMundo.cava!(@sobrevivente, mapa: @mapa, col: inteiro(:col), lin: inteiro(:lin),
                                                              minuto: @minuto, mundo: @mundo)
    render json: feito.merge(inventario: inventario_para_api), status: :ok
  end

  # POST /player/groups/:group_id/vila/coleta/fabricar { receita } → 201 com a fabricação (a entrega pela agenda)
  def fabricar
    feito = Sobreviventes::ColetaNoMundo.fabrica!(@sobrevivente, api_index: params.require(:receita), minuto: @minuto,
                                                                 mundo: @mundo, mapa: @mapa, col: celula_opcional(:col),
                                                                 lin: celula_opcional(:lin))
    render json: { fabricacao: feito, inventario: inventario_para_api }, status: :created
  end

  # POST …/vila/coleta/dar { api_index, quantidade } — fora da produção: um item do catálogo da coleta na mão
  def dar
    api = params.require(:api_index).to_s
    raise Sobreviventes::Coleta::Recusa, 'fora do catálogo da coleta' unless Sobreviventes::Coleta::ITENS.key?(api)

    @sobrevivente.with_lock { Sobreviventes::Inventario.adiciona!(@sobrevivente, api => inteiro(:quantidade)) }
    render json: { inventario: inventario_para_api }, status: :ok
  end

  # POST …/vila/coleta/por { battle_map_id, col, lin, coletavel } — fora da produção: um coletável no bloco
  def por
    nome = params.require(:coletavel).to_s
    raise Sobreviventes::Coleta::Recusa, 'coletável desconhecido' unless Sobreviventes::Coleta::COLETAVEIS.key?(nome)

    feito = MapaBloco.transaction do
      Sobreviventes::ColetaNoMundo.poe!(@mapa, col: inteiro(:col), lin: inteiro(:lin), coletavel: nome, ator: @current_user)
    end
    render json: feito, status: :created
  end

  private

  # a ficha lida do `sheet_id` (a do usuário, ou qualquer uma se for DM); nil sem o parâmetro
  def ficha_do_patrulheiro
    return nil if params[:sheet_id].blank?

    # só lê a ficha: quem amarra é a conjura das magias da caça (cada ficha seria uma reserva a mais de espaços)
    Sobreviventes::Patrulheiro.le(Sobreviventes::Patrulheiro.ficha!(@current_user, params[:sheet_id]))
  end

  def inventario_para_api
    Sobreviventes::Inventario.para_api(@sobrevivente.reload, minuto: @minuto)
  end

  def inteiro(nome)
    texto = params.require(nome).to_s
    raise Sobreviventes::Coleta::Recusa, "#{nome} deve ser um inteiro a partir de 0" unless texto.match?(/\A\d+\z/)

    texto.to_i
  end

  def set_mapa_para_fogueira
    return if params[:battle_map_id].blank?

    set_mapa
  end

  def celula_opcional(nome)
    inteiro(nome) if params[nome].present?
  end

  def garante_o_catalogo
    Sobreviventes::CatalogoDaColeta.garante!
  end

  def exige_de_pe
    return if Sobreviventes::Saude.de_pe?(@sobrevivente)

    render json: { errors: 'o sobrevivente não está de pé' }, status: :unprocessable_entity
  end

  def set_sobrevivente
    @sobrevivente = @vila.sobreviventes.find_by(user_id: @current_user.id)
    return if @sobrevivente

    render json: { errors: 'crie o sobrevivente primeiro' }, status: :unprocessable_entity
  end

  # o mapa em blocos do grupo (os mapas da vila); o de outro grupo é 404
  def set_mapa
    @mapa = mapas_em_blocos.find_by(id: params[:battle_map_id])
    render json: { errors: 'Not found' }, status: :not_found unless @mapa
  end

  # a agenda vencida corre antes da ação, com o batimento que havia
  def alcanca_o_mundo
    @agora = Time.current
    Mundo::Avanca.call(@mundo, agora: @agora, limite: LIMITE_POR_LEITURA)
    @minuto = @mundo.reload.minuto_em(@agora)
    @sobrevivente.reload
  end
end
