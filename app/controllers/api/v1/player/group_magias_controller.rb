# frozen_string_literal: true

# O livro de espaços do sobrevivente (doc 52 C6.2a): o teto vem da ficha, o gasto mora no sobrevivente (`LivroDeEspacos`).
class Api::V1::Player::GroupMagiasController < ApplicationController
  include DonoDaVila

  LIMITE_POR_LEITURA = 50

  before_action :authorize_request
  before_action :set_dono
  before_action :set_vila
  before_action :set_mundo
  before_action :set_sobrevivente
  before_action :alcanca_o_mundo
  before_action :exige_de_pe, only: %i[gasta cria recuperacao_arcana concentra]
  # (C6.3) a concentração que começa ou cai muda o tutorial da caça: os outros relêem (só a ação; nada de bloco)
  # (Fable 2ª #10) só publica quando o estado mudou (`@concentracao_mudou`, posto pela ação)
  after_action(only: %i[concentra encerra]) { publica_a_concentracao }

  rescue_from Sobreviventes::Caca::Recusa do |e|
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  rescue_from Sobreviventes::Patrulheiro::FichaNaoAchada do |e|
    render json: { errors: e.message }, status: :forbidden
  end

  rescue_from ActionController::ParameterMissing do |e|
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  # GET { sheet_id? } → { livro: { espacos: [{ circulo, total, gastos }], pacto: { circulo, total, gastos } | null,
  #   recuperacao_arcana_usada, ficha_id } }. NÃO amarra a ficha: mostra pela amarrada, senão pela `sheet_id` (autorizada), senão
  # pelo teto da classe do sobrevivente. `ficha_id` é a amarrada (ou null).
  def show
    render json: { livro: livro_do(ficha_a_mostrar) }, status: :ok
  end

  # POST { circulo, pacto?, chave?, sheet_id? } → { livro } (a `chave` do cliente, até 64 caracteres, deixa um recibo: repetida, não gasta de novo)
  def gasta
    sheet = ficha_a_usar
    Sobreviventes::LivroDeEspacos.gasta!(@sobrevivente, sheet: sheet, circulo: params.require(:circulo), pacto: pacto?, chave: params[:chave].presence)
    render json: { livro: livro_do(sheet) }, status: :ok
  end

  # POST { circulo, chave, sheet_id? } → { livro } (a Fonte de Magia, criar: baixa 1 gasto do círculo ou soma 1 `extra`; a `chave` é o recibo)
  def cria
    sheet = ficha_a_usar
    Sobreviventes::LivroDeEspacos.cria!(@sobrevivente, sheet: sheet, circulo: params.require(:circulo), chave: params[:chave].presence)
    render json: { livro: livro_do(sheet) }, status: :ok
  end

  # POST { chave } → { livro } (a conjura do cliente falhou depois do gasto otimista; vale o recibo da `chave`, sem recibo 422)
  def devolve
    Sobreviventes::LivroDeEspacos.devolve!(@sobrevivente, chave: params.require(:chave))
    render json: { livro: livro_do(ficha_a_mostrar) }, status: :ok
  end

  # POST { circulos: [..], sheet_id? } → { livro } (Recuperação Arcana do Mago)
  def recuperacao_arcana
    sheet = ficha_a_usar
    Sobreviventes::LivroDeEspacos.recuperacao_arcana!(@sobrevivente, sheet: sheet, circulos: params.permit(circulos: []).fetch(:circulos, []))
    render json: { livro: livro_do(sheet) }, status: :ok
  end

  # (C6.2d) POST { magia, ate_min, alvo?, especie? } → { concentracao, magias }. A concentração que nasceu na luta (10 min ou mais)
  # entra no livro e derruba a anterior; `ate_min` é o relógio do jogo; repetir é idempotente.
  def concentra
    antes = Sobreviventes::MagiaDaCaca.ativas(@sobrevivente, @minuto)['concentracao']
    c = Sobreviventes::MagiaDaCaca.concentra!(@sobrevivente, magia: params.require(:magia), ate_min: params.require(:ate_min), minuto: @minuto,
                                                              alvo: params[:alvo].presence, especie: params[:especie].presence)
    magias = Sobreviventes::MagiaDaCaca.ativas(@sobrevivente.reload, @minuto)
    @concentracao_mudou = magias['concentracao'] != antes
    render json: { concentracao: c, magias: magias }, status: :ok
  end

  # (C6.2d) POST { motivo? } → { encerrou, magias }. A concentração caiu na luta (TR de CON, 0 PV, outra concentração); de pé ou não.
  def encerra
    encerrou = Sobreviventes::MagiaDaCaca.encerra!(@sobrevivente)
    @concentracao_mudou = encerrou ? true : false
    render json: { encerrou: encerrou, motivo: params[:motivo].to_s.first(40).presence, magias: Sobreviventes::MagiaDaCaca.ativas(@sobrevivente.reload, @minuto) },
           status: :ok
  end

  private

  def publica_a_concentracao
    return unless response.successful? && @concentracao_mudou
    return if response.headers['X-Comando-Repetido']

    publica_evento('caca', { acao: 'concentracao', sob: @sobrevivente&.id }.compact)
  rescue StandardError => e # (Fable 2ª #3)
    Rails.logger.warn("[C6.3] evento da concentração não publicado: #{e.class}: #{e.message}")
  end

  # a ficha que AMARRA (gasta, recuperação arcana): a `sheet_id`, se veio; senão a já amarrada; senão nil (o teto da classe)
  def ficha_a_usar
    return ficha_amarrada unless params[:sheet_id].present?

    Sobreviventes::Patrulheiro.amarra!(@sobrevivente, Sobreviventes::Patrulheiro.ficha!(@current_user, params[:sheet_id]))
  end

  # a ficha só para MOSTRAR (sem amarrar): a amarrada, senão a `sheet_id` autorizada, senão nil
  def ficha_a_mostrar
    ficha_amarrada || (params[:sheet_id].present? ? Sobreviventes::Patrulheiro.ficha!(@current_user, params[:sheet_id]) : nil)
  end

  def ficha_amarrada
    id = (@sobrevivente.tutorial || {})['ficha_da_caca']
    id && Sheet.find_by(id: id)
  end

  def livro_do(sheet)
    @sobrevivente.reload
    Sobreviventes::LivroDeEspacos.estado(@sobrevivente, sheet).merge(ficha_id: ficha_amarrada&.id)
  end

  def pacto?
    params[:pacto].to_s == 'true'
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

  def alcanca_o_mundo
    @agora = Time.current
    Mundo::Avanca.call(@mundo, agora: @agora, limite: LIMITE_POR_LEITURA)
    @minuto = @mundo.reload.minuto_em(@agora)
    @sobrevivente.reload
  end
end
