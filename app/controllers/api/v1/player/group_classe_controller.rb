# frozen_string_literal: true

# A CLASSE do sobrevivente da conta na vila (R6, `roteiro-dos-dias.md` §12): o catálogo das 3 classes e o estado da escolha, a
# escolha (uma vez, só depois da 1ª defesa da vila), o Retomar o Fôlego do guerreiro e a Mão Mágica do mago. O Raio de Fogo
# entra pelo ataque da caça (`modo: truque`) e pelo acender da fogueira (`truque:`). Fora da produção: abrir a escolha na hora.
#
# Como a saúde: alcança a agenda vencida antes de agir; toda ação pede que a conta participe da vila e tenha sobrevivente; a
# recusa da regra é 422 com a mensagem.
class Api::V1::Player::GroupClasseController < ApplicationController
  include DonoDaVila

  # a mesma régua da leitura do mundo (`GroupMundosController::LIMITE_POR_LEITURA`)
  LIMITE_POR_LEITURA = 50

  before_action :authorize_request
  before_action :set_dono
  before_action :set_vila
  before_action :set_mundo
  before_action :set_sobrevivente
  before_action :garante_o_catalogo, only: [:mao_magica]
  before_action :alcanca_o_mundo
  before_action :set_mapa, only: [:mao_magica]

  rescue_from Sobreviventes::Coleta::Recusa do |e|
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  # GET /player/groups/:group_id/vila/classe → o catálogo, se a escolha está aberta e a classe de agora
  def show
    responde
  end

  # POST …/vila/classe/escolher { classe, pericias: [...], estilo? } → 201 com o sobrevivente (a classe, os PV do nível 1)
  def escolher
    Sobreviventes::Classe.escolhe!(@sobrevivente, classe: params.require(:classe).to_s, pericias: lista(:pericias),
                                                  estilo: params[:estilo].presence)
    responde(status: :created)
  end

  # POST …/vila/classe/folego → a cura do Retomar o Fôlego (ação bônus do guerreiro)
  def folego
    feito = Sobreviventes::Classe.retomar_o_folego!(@sobrevivente, minuto: @minuto)
    responde({ folego: feito })
  end

  # POST …/vila/classe/mao_magica { battle_map_id, bc, bl, objeto_id, col, lin } → o que a Mão Mágica trouxe (a coleta à distância)
  def mao_magica
    feito = Sobreviventes::Classe.mao_magica!(
      @sobrevivente, mapa: @mapa, bc: inteiro(:bc), bl: inteiro(:bl), objeto_id: params.require(:objeto_id), col: inteiro(:col),
                     lin: inteiro(:lin), minuto: @minuto, mundo: @mundo, ator: @current_user,
    )
    render json: feito.merge(classe: Sobreviventes::Classe.estado(@sobrevivente.reload),
                             inventario: Sobreviventes::Inventario.para_api(@sobrevivente)), status: :ok
  end

  # POST …/vila/classe/abrir — FORA DA PRODUÇÃO: marca a 1ª defesa da vila como vencida (abre a escolha sem esperar a onda)
  def abrir
    mapa = Sobreviventes::Palicada.mapa_da_vila(@vila)
    centro = mapa&.recursos&.dig('vila_da_coluna')
    raise Sobreviventes::Coleta::Recusa, 'a vila da coluna ainda não existe' unless centro.is_a?(Hash)

    mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => centro.merge('primeira_defesa_em' => centro['primeira_defesa_em'] || @minuto)))
    responde
  end

  # POST …/vila/classe/prova — FORA DA PRODUÇÃO: solta o lobo da prova da arma AGORA para o sobrevivente (ignora a hora e o passo)
  def prova
    mapa = Sobreviventes::Palicada.mapa_da_vila(@vila)
    raise Sobreviventes::Coleta::Recusa, 'a vila da coluna ainda não existe' unless mapa

    registro = mapa.with_lock do
      atual = mapa.recursos.dig('prova_da_arma', @sobrevivente.id.to_s)
      raise Sobreviventes::Coleta::Recusa, 'o lobo da prova já está solto' if atual && atual['estado'] == 'solta'

      Sobreviventes::ProvaDaArma.solta!(mapa, @vila, @sobrevivente, @minuto, Time.current, ensaio: true)
    end
    raise Sobreviventes::Coleta::Recusa, 'sem lugar para o lobo da prova' unless registro

    responde({ prova_da_arma: registro })
  end

  private

  def responde(extra = {}, status: :ok)
    render json: extra.merge(classe: Sobreviventes::Classe.estado(@sobrevivente.reload),
                             sobrevivente: @sobrevivente.para_api), status: status
  end

  def lista(nome)
    valor = params.require(nome)
    raise Sobreviventes::Coleta::Recusa, "#{nome} deve ser uma lista" unless valor.is_a?(Array)

    valor.map(&:to_s)
  end

  def inteiro(nome)
    texto = params.require(nome).to_s
    raise Sobreviventes::Coleta::Recusa, "#{nome} deve ser um inteiro a partir de 0" unless texto.match?(/\A\d+\z/)

    texto.to_i
  end

  def garante_o_catalogo
    Sobreviventes::CatalogoDaColeta.garante!
  end

  def set_sobrevivente
    @sobrevivente = @vila.sobreviventes.find_by(user_id: @current_user.id)
    return if @sobrevivente

    render json: { errors: 'crie o sobrevivente primeiro' }, status: :unprocessable_entity
  end

  def set_mapa
    @mapa = mapas_em_blocos.find_by(id: params[:battle_map_id])
    render json: { errors: 'Not found' }, status: :not_found unless @mapa
  end

  def alcanca_o_mundo
    agora = Time.current
    Mundo::Avanca.call(@mundo, agora: agora, limite: LIMITE_POR_LEITURA)
    @minuto = @mundo.reload.minuto_em(agora)
    @sobrevivente.reload
  end
end
