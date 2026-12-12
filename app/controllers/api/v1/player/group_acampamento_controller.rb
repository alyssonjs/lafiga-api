# frozen_string_literal: true

# O ACAMPAMENTO do sobrevivente da conta na vila do grupo (L1.13, `sobrevivencia.md` §4.5, §4.10, §4.11, §4.13 e §11): a
# faixa térmica com cada parte, o clima, as fogueiras por perto, o abrigo e o aviso do pôr do sol; pôr o kit no bloco,
# acender, alimentar e apagar a fogueira, entrar e sair do alpendre e informar a posição. Sem tela ainda: o HUD e o
# motor leem daqui.
#
# Como a coleta: alcança a agenda vencida antes de agir (a fogueira que já devia ter apagado apaga antes), pede que a
# conta participe da vila e tenha sobrevivente (de pé, para agir), e a recusa da regra é 422 com a mensagem. O mapa é
# um dos mapas em blocos do grupo (404 fora dele). A célula é sempre a do PÉ da peça (`col`, `lin` do mapa).
class Api::V1::Player::GroupAcampamentoController < ApplicationController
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
  before_action :exige_de_pe, except: [:show, :sair_do_abrigo, :clima]
  before_action :set_mapa, except: [:show, :sair_do_abrigo, :clima]
  # (doc 28, MW2) as outras contas do servidor veem a mudança
  after_action(only: [:colocar, :acender, :portao, :acender_tocha, :alimentar, :apagar, :abrigar, :sair_do_abrigo]) { publica_a_mudanca('acampamento') }

  rescue_from Sobreviventes::Coleta::Recusa do |e|
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  # GET /player/groups/:group_id/vila/acampamento
  def show
    responde
  end

  # POST …/vila/acampamento/colocar { battle_map_id, col, lin, item, rumo? } → 201 (o kit sai do inventário); o `rumo`
  # (u ou v) é do trecho e do portão da paliçada
  def colocar
    feito = Sobreviventes::Acampamento.coloca!(@sobrevivente, mapa: @mapa, col: inteiro(:col), lin: inteiro(:lin),
                                                              item: params.require(:item), minuto: @minuto, ator: @current_user,
                                                              rumo: params[:rumo].presence)
    responde({ colocou: feito }, status: :created)
  end

  # POST …/vila/acampamento/recolher { battle_map_id, col, lin } → 200 { acampamento, inventario } (a armadilha volta ao inventário; o preso solta, a carcaça fica; 422 sem peça sua ali)
  def recolher
    feito = Sobreviventes::ArmadilhaDeCaca.recolhe!(@sobrevivente, mapa: @mapa, col: inteiro(:col), lin: inteiro(:lin), ator: @current_user)
    responde({ recolheu: feito })
  end

  # POST …/vila/acampamento/acender { battle_map_id, col, lin, truque? } → 200 com o teste (acendeu ou não); `truque:
  # raio-de-fogo` (R6) acende sem a lasca
  def acender
    feito = Sobreviventes::Acampamento.acende!(@sobrevivente, mapa: @mapa, col: inteiro(:col), lin: inteiro(:lin),
                                                              minuto: @minuto, mundo: @mundo, vila: @vila, ator: @current_user,
                                                              truque: params[:truque].presence)
    responde({ acender: feito })
  end

  # POST …/vila/acampamento/portao { battle_map_id, col, lin } → abre ou fecha o portão da paliçada (R4)
  def portao
    feito = Sobreviventes::Acampamento.alterna_o_portao!(@sobrevivente, mapa: @mapa, col: inteiro(:col), lin: inteiro(:lin),
                                                                        ator: @current_user)
    responde({ portao: feito })
  end

  # POST …/vila/acampamento/acender_tocha { battle_map_id, col, lin } → acende a tocha de poste perto de fogo (R4)
  def acender_tocha
    feito = Sobreviventes::Acampamento.acende_a_tocha!(@sobrevivente, mapa: @mapa, col: inteiro(:col), lin: inteiro(:lin),
                                                                      minuto: @minuto, vila: @vila, ator: @current_user)
    responde({ tocha: feito })
  end

  # POST …/vila/acampamento/alimentar { battle_map_id, col, lin, graveto, lenha }
  def alimentar
    feito = Sobreviventes::Acampamento.alimenta!(
      @sobrevivente, mapa: @mapa, col: inteiro(:col), lin: inteiro(:lin), graveto: inteiro(:graveto, padrao: 0),
                     lenha: inteiro(:lenha, padrao: 0), minuto: @minuto, mundo: @mundo, ator: @current_user,
    )
    responde({ alimentou: feito })
  end

  # POST …/vila/acampamento/apagar { battle_map_id, col, lin }
  def apagar
    feito = Sobreviventes::Acampamento.apaga!(@sobrevivente, mapa: @mapa, col: inteiro(:col), lin: inteiro(:lin),
                                                             minuto: @minuto, ator: @current_user)
    responde({ apagou: feito })
  end

  # POST …/vila/acampamento/salvar { battle_map_id, col, lin, pe_col?, pe_lin? } → a fogueira acesa vira o ponto de volta
  # (doc 54 S5a); o pé ao lado, fora de combate
  def salvar
    pe = params[:pe_col].present? ? { col: inteiro(:pe_col), lin: inteiro(:pe_lin) } : nil
    feito = Sobreviventes::Acampamento.salva_na_fogueira!(@sobrevivente, mapa: @mapa, col: inteiro(:col), lin: inteiro(:lin),
                                                                         minuto: @minuto, agora: Time.current, pe: pe)
    responde({ salvou: feito })
  end

  # POST …/vila/acampamento/abrigar { battle_map_id, col, lin } (o pé do alpendre)
  def abrigar
    Sobreviventes::Acampamento.abriga!(@sobrevivente, mapa: @mapa, col: inteiro(:col), lin: inteiro(:lin),
                                                      minuto: @minuto, vila: @vila)
    Mundo::Agenda::HoraGelada.marca_a_proxima(@mundo, @vila, @minuto)
    responde
  end

  # POST …/vila/acampamento/sair_do_abrigo
  def sair_do_abrigo
    Sobreviventes::Acampamento.sai_do_abrigo!(@sobrevivente, minuto: @minuto, vila: @vila)
    responde
  end

  # POST …/vila/acampamento/posicao { battle_map_id, col, lin } — a célula em que o sobrevivente está
  def posicao
    Sobreviventes::Acampamento.posiciona!(@sobrevivente, mapa: @mapa, col: inteiro(:col), lin: inteiro(:lin),
                                                         minuto: @minuto, vila: @vila)
    Mundo::Agenda::HoraGelada.marca_a_proxima(@mundo, @vila, @minuto)
    responde
  end

  # POST …/vila/acampamento/clima { chuva: nenhuma | fraca | forte, vento_forte, duracao_min } — fora da produção: o
  # clima de agora pela agenda (o L1.9 o marcará pela semente)
  def clima
    chuva = params.require(:chuva).to_s
    raise Sobreviventes::Coleta::Recusa, "chuva é #{Sobreviventes::Termica::CHUVAS.join(', ')}" unless Sobreviventes::Termica::CHUVAS.include?(chuva)

    duracao = params[:duracao_min].present? ? inteiro(:duracao_min) : nil
    raise Sobreviventes::Coleta::Recusa, 'duracao_min deve ser positivo' if duracao&.zero?

    Mundo::Agenda::Clima.marca(@mundo, @vila, minuto: @minuto, chuva: chuva,
                                              vento_forte: ActiveModel::Type::Boolean.new.cast(params[:vento_forte]) == true,
                                              duracao_min: duracao, origem: 'dev')
    Mundo::Avanca.call(@mundo, agora: @agora, limite: LIMITE_POR_LEITURA)
    @vila.reload
    responde
  end

  private

  def responde(extra = {}, status: :ok)
    acampamento = Sobreviventes::Acampamento.para_api(@sobrevivente.reload, vila: @vila.reload, mundo: @mundo, minuto: @minuto)
    render json: extra.merge(acampamento: acampamento, inventario: Sobreviventes::Inventario.para_api(@sobrevivente)),
           status: status
  end

  def inteiro(nome, padrao: nil)
    return padrao if !padrao.nil? && params[nome].blank?

    texto = params.require(nome).to_s
    raise Sobreviventes::Coleta::Recusa, "#{nome} deve ser um inteiro a partir de 0" unless texto.match?(/\A\d+\z/)

    texto.to_i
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

  # a agenda vencida corre antes da ação, com o batimento que havia; a vila se relê depois dela (o clima que o `Avanca`
  # acabou de trocar vale para a ação: a chuva forte vencida recusa o acender sem coifa)
  def alcanca_o_mundo
    @agora = Time.current
    Mundo::Avanca.call(@mundo, agora: @agora, limite: LIMITE_POR_LEITURA)
    @minuto = @mundo.reload.minuto_em(@agora)
    @vila.reload
    @sobrevivente.reload
  end
end
