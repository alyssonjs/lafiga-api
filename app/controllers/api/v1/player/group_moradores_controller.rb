# frozen_string_literal: true

# Os MORADORES da vila da coluna (R3, DD-188): o construtor, a ferreira e o coureiro. A lista com o estado de cada um, abrir
# a porta do trancado e socorrer o caído. O estado mora no mapa do servidor (`Servidores::Moradores`); a agenda vencida corre
# antes da ação, como nas outras ações da vila. O mapa é o do `battle_map_id` ou, sem ele, o que tem a vila da coluna.
class Api::V1::Player::GroupMoradoresController < ApplicationController
  include DonoDaVila

  LIMITE_POR_LEITURA = 50

  before_action :authorize_request
  before_action :set_dono
  before_action :set_vila
  before_action :set_mundo
  before_action :set_sobrevivente
  before_action :alcanca_o_mundo
  before_action :exige_de_pe, only: [:abre, :socorre, :alimenta, :acolhe, :seguir]
  before_action :set_mapa
  # (doc 28, MW2) as outras contas do servidor veem a mudança
  after_action(only: [:abre, :socorre, :alimenta, :acolhe, :seguir, :ficar]) { publica_a_mudanca('moradores') }

  rescue_from Servidores::Moradores::Recusa, Sobreviventes::Companheiro::Recusa, Servidores::Andarilhos::Recusa do |e|
    render json: { errors: e.message }, status: :unprocessable_entity
  end
  rescue_from Servidores::Moradores::NaoEncontrado do
    render json: { errors: 'Not found' }, status: :not_found
  end

  # GET /player/servidores/:servidor_id/vila/moradores → { moradores: [...], meta: { total }, lugares: { moinho_velho }, guarnicao,
  # companheiro, andarilhos } (vazio sem a vila da coluna). R8: lê também o que o relógio da leitura resolve (o moinho velho que
  # espera os blocos, os andarilhos do dia 10 e a cura do companheiro).
  def index
    avanca_o_que_espera if @mapa
    lista = @mapa ? Servidores::Moradores.lista(@mapa, minuto: @minuto) : []
    render json: { moradores: lista, meta: { total: lista.size }, lugares: { moinho_velho: Servidores::MoinhoVelho.lugar(@mapa) },
                   guarnicao: Servidores::Vigilia.guarnicao(@mapa, @minuto), companheiro: Sobreviventes::Companheiro.para_api(@mapa),
                   andarilhos: Servidores::Andarilhos.para_api(@mapa) }, status: :ok
  end

  # POST …/vila/moradores/:npc/abre → { morador, ja_estava }; 422 longe da porta ou com lobo por perto
  def abre
    render json: Servidores::Moradores.abre!(@mapa, @sobrevivente, params[:npc], minuto: @minuto), status: :ok
  end

  # POST …/vila/moradores/:npc/socorre → { morador, ja_estava }; 422 longe do caído ou se ele já fugiu
  def socorre
    render json: Servidores::Moradores.socorre!(@mapa, @sobrevivente, params[:npc], minuto: @minuto), status: :ok
  end

  # POST …/vila/moradores/:npc/alimenta { item? } → { morador, ja_estava, porcoes, itens, inventario }; a Lia pede 2 porções
  def alimenta
    r = Servidores::Moradores.alimenta!(@mapa, @sobrevivente, params[:npc], minuto: @minuto, item: params[:item])
    render json: r.merge(inventario: Sobreviventes::Inventario.para_api(@sobrevivente.reload)), status: :ok
  end

  # POST …/vila/andarilhos/acolhe → { andarilhos, ja_estava }; 404 sem andarilhos na trilha, 422 longe deles
  def acolhe
    render json: Servidores::Andarilhos.acolhe!(@mapa, @sobrevivente, minuto: @minuto), status: :ok
  end

  # POST …/vila/companheiro/seguir → { companheiro, ja_estava }; 422 `<nome> está com <quem>` se outro jogador o tem
  def seguir
    render json: Sobreviventes::Companheiro.seguir!(@mapa, @sobrevivente, minuto: @minuto), status: :ok
  end

  # POST …/vila/companheiro/ficar → { companheiro, ja_estava }; só quem o tem manda
  def ficar
    render json: Sobreviventes::Companheiro.ficar!(@mapa, @sobrevivente, minuto: @minuto), status: :ok
  end

  # Só fora da produção — POST …/vila/dev/andarilhos/chama: os andarilhos aparecem agora (sem a hora nem a condição)
  def dev_chama_andarilhos
    chamou = @mapa.with_lock { Servidores::Andarilhos.chama!(@mapa, minuto: @minuto, forcar: true) }
    render json: { chamou: chamou, andarilhos: Servidores::Andarilhos.para_api(@mapa.reload) }, status: :ok
  end

  # Só fora da produção — POST …/vila/dev/moradores/chega_ja: quem está `a_caminho` chega agora (a Lia, o guarda, o companheiro)
  def dev_chega_ja
    @mapa.with_lock do
      vila = @mapa.recursos['vila_da_coluna']
      moradores = vila.fetch('moradores', []).map { |m| m['estado'] == 'a_caminho' ? m.merge('chega_em' => @minuto) : m }
      @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => vila.merge('moradores' => moradores)))
    end
    lista = Servidores::Moradores.lista(@mapa.reload, minuto: @minuto)
    render json: { moradores: lista, meta: { total: lista.size } }, status: :ok
  end

  private

  # o que o relógio da leitura resolve sem agenda (cada um com a trava do mapa, só se há o que fazer)
  def avanca_o_que_espera
    @mapa.with_lock { Servidores::MoinhoVelho.semeia!(@mapa, ator: @current_user) } if Servidores::MoinhoVelho.espera_semear?(@mapa)
    @mapa.with_lock { Servidores::Andarilhos.chama!(@mapa, minuto: @minuto) } if @mapa.recursos['andarilhos'].blank?
    @mapa.with_lock { Sobreviventes::Companheiro.resolve!(@mapa, @minuto) } if Sobreviventes::Companheiro.precisa_resolver?(@mapa, @minuto)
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

  # o mapa pedido (404 fora do grupo/servidor) ou o que tem a vila da coluna; sem ele a lista é vazia e as ações dão 404
  def set_mapa
    if params[:battle_map_id].present?
      @mapa = mapas_em_blocos.find_by(id: params[:battle_map_id])
      render json: { errors: 'Not found' }, status: :not_found unless @mapa
    else
      @mapa = mapas_em_blocos.find_by("recursos ? 'vila_da_coluna'")
      render json: { errors: 'Not found' }, status: :not_found if @mapa.nil? && action_name != 'index'
    end
  end

  def alcanca_o_mundo
    @agora = Time.current
    Mundo::Avanca.call(@mundo, agora: @agora, limite: LIMITE_POR_LEITURA)
    @minuto = @mundo.reload.minuto_em(@agora)
    @sobrevivente.reload
  end
end
