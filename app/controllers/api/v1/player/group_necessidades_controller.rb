# frozen_string_literal: true

# AS NECESSIDADES do sobrevivente da conta na vila do grupo (L1.11, `sobrevivencia.md` §4.2–§4.6 e §7): ler, comer,
# beber, deitar, levantar e o batimento (quem está online). Sem tela ainda (DD-50): o HUD do L1.16 lê daqui.
#
# Antes de agir, alcança a agenda vencida do mundo (como a leitura do mundo): a virada do dia que já devia ter corrido
# corre antes, com o batimento que havia (quem voltou depois de sumir não paga o tempo fora). Toda ação pede que a conta
# participe da vila e tenha sobrevivente; o minuto de jogo é o do relógio do grupo no "agora" desta requisição. A recusa
# da regra é 422 com a mensagem.
#
# - **Comer e beber** gastam UMA unidade de um item do inventário (`item_id`): a comida pelo `props['comida_g']` ou pela
#   ração do catálogo (`Necessidades::COMIDA_DO_CATALOGO_G`), a água pelo `props['agua_ml']`. O item com `props['vira_ao_usar']` deixa
#   o outro no lugar (o cantil de casca cheio → o vazio, L1.12). As gramas e os mL soltos
#   (`gramas`, `ml`) só fora da produção, para testar antes do forrageio (L1.12) e do riacho (L1.8).
# - **O batimento** grava a hora real; quem volta depois de sumir ganha a proteção de 5 min reais. Antes de gravar, o
#   relógio do corpo do L1.14 anda com o batimento anterior (`Saude.conta_o_corpo!`).
class Api::V1::Player::GroupNecessidadesController < ApplicationController
  include DonoDaVila

  # a mesma régua da leitura do mundo (`GroupMundosController::LIMITE_POR_LEITURA`)
  LIMITE_POR_LEITURA = 50

  class Recusa < StandardError; end

  before_action :authorize_request
  before_action :set_dono
  before_action :set_vila
  before_action :set_mundo
  before_action :set_sobrevivente
  before_action :alcanca_o_mundo
  before_action :exige_de_pe, only: [:comer, :beber, :deitar, :levantar]

  rescue_from Recusa do |e|
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  # GET /player/groups/:group_id/vila/necessidades
  def show
    responde
  end

  # POST /player/groups/:group_id/vila/necessidades/comer { item_id } (fora da produção também { gramas })
  def comer
    gramas = @sobrevivente.with_lock do
      g = params[:item_id].present? ? gasta_o_item!(:comida) : solto(:gramas)
      @sobrevivente.update!(comida_g_hoje: @sobrevivente.comida_g_hoje + g)
      g
    end
    responde(comeu: { gramas: gramas })
  end

  # POST /player/groups/:group_id/vila/necessidades/beber { item_id } (fora da produção também { ml })
  def beber
    ml = @sobrevivente.with_lock do
      m = params[:item_id].present? ? gasta_o_item!(:agua) : solto(:ml)
      @sobrevivente.update!(agua_ml_hoje: @sobrevivente.agua_ml_hoje + m)
      m
    end
    responde(bebeu: { ml: ml })
  end

  # POST /player/groups/:group_id/vila/necessidades/deitar → começa o descanso longo (quem já deitou segue deitado)
  def deitar
    @sobrevivente.with_lock { Sobreviventes::Descanso.deita!(@sobrevivente, minuto: @minuto) }
    responde
  end

  # POST /player/groups/:group_id/vila/necessidades/levantar → fecha o descanso (8 h passadas) ou o interrompe
  def levantar
    conta = @sobrevivente.with_lock { Sobreviventes::Descanso.levanta!(@sobrevivente, minuto: @minuto, mundo: @mundo) }
    responde(levantou: conta)
  end

  # POST /player/groups/:group_id/vila/necessidades/batimento → a hora real do online; vale também para o morto (o
  # relógio do corpo anda com o dono online)
  def batimento
    voltou = @sobrevivente.with_lock do
      anterior = @sobrevivente.batimento_em
      Sobreviventes::Saude.conta_o_corpo!(@sobrevivente, anterior: anterior, agora: @agora)
      conta = Sobreviventes::Necessidades.batimento(
        anterior_ms: anterior && Mundo::Relogio.ms(anterior),
        protegido_ms: @sobrevivente.protegido_ate && Mundo::Relogio.ms(@sobrevivente.protegido_ate),
        agora_ms: Mundo::Relogio.ms(@agora),
      )
      atributos = { batimento_em: @agora,
                    protegido_ate: conta['voltou'] ? @agora + protecao : @sobrevivente.protegido_ate }
      if conta['voltou'] && anterior
        atributos[:ultima_ausencia] = { 'desde_ms' => Mundo::Relogio.ms(anterior),
                                        'ate_ms' => Mundo::Relogio.ms(@agora), 'vista' => false }
      end
      @sobrevivente.update!(atributos)
      conta['voltou']
    end
    # a vila de antes do L1.11 (ou a que nunca teve virada) ganha a próxima; idempotente pela chave do dia
    Mundo::Agenda::ViradaDoDia.marca_a_proxima(@mundo, @vila, @minuto)
    # quem está online mantém a hora gelada pela térmica andando (L1.13); idempotente pela chave da hora
    Mundo::Agenda::HoraGelada.marca_a_proxima(@mundo, @vila, @minuto)
    responde(batimento: { voltou: voltou })
  end

  private

  def responde(extra = {})
    necessidades = Sobreviventes::Necessidades.para_api(@sobrevivente.reload, minuto: @minuto,
                                                                               agora_ms: Mundo::Relogio.ms(@agora))
    render json: { necessidades: necessidades }.merge(extra), status: :ok
  end

  # a proteção em segundos reais, como `ActiveSupport::Duration` (a soma com o `Time` não passa por ponto flutuante)
  def protecao
    Sobreviventes::Necessidades::PROTECAO_AO_VOLTAR_S.seconds
  end

  # Gasta UMA unidade do item do inventário e devolve as gramas de comida ou os mL de água dela.
  def gasta_o_item!(tipo)
    Sobreviventes::Inventario.estraga!(@sobrevivente, @minuto) if @minuto # a carne que passou da validade já não está lá
    linha = @sobrevivente.itens.includes(:item).find_by(item_id: params[:item_id])
    raise Recusa, 'o item não está no inventário' unless linha

    n = Sobreviventes::Necessidades
    valor = if tipo == :comida
              n.comida_do_item_g(api_index: linha.item.api_index, props: linha.item.props)
            else
              n.agua_do_item_ml(props: linha.item.props)
            end
    raise Recusa, (tipo == :comida ? 'isso não se come' : 'isso não se bebe') unless valor.positive?

    Sobreviventes::Inventario.tira!(@sobrevivente, linha.item.api_index => 1) # pela validade: sai o mais velho
    # o que fica depois de usar (L1.12): o cantil de casca cheio, bebido, volta a ser o vazio
    vira = (linha.item.props || {})['vira_ao_usar']
    Sobreviventes::Inventario.adiciona!(@sobrevivente, vira => 1) if vira.present? && Item.exists?(api_index: vira)
    valor
  end

  # As gramas ou os mL soltos: só fora da produção (o mesmo critério das rotas de dev).
  def solto(nome)
    raise Recusa, 'escolha um item do inventário' if Rails.env.production? || params[nome].blank?

    texto = params[nome].to_s
    raise Recusa, "#{nome} deve ser um inteiro positivo" unless texto.match?(/\A\d+\z/) && texto.to_i.positive?

    texto.to_i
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

  # a agenda vencida corre antes da ação, com o batimento que havia
  def alcanca_o_mundo
    @agora = Time.current
    Mundo::Avanca.call(@mundo, agora: @agora, limite: LIMITE_POR_LEITURA)
    @minuto = @mundo.reload.minuto_em(@agora)
    @sobrevivente.reload
  end
end
