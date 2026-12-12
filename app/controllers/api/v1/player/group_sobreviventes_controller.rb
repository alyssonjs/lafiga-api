# frozen_string_literal: true

# O sobrevivente da conta na vila do grupo (L1.10, `sobrevivencia.md` §4.1): ler, criar, editar (`06-edicao-do-personagem.md`)
# e o catálogo da tela de criação.
# Ler e criar pedem que a conta participe da vila (`/vila/entrar` antes); o catálogo só pede ser do grupo, ou nada
# (`GET /player/servidores/criacao`: o mundo novo, que só nasce no "Começar").
class Api::V1::Player::GroupSobreviventesController < ApplicationController
  include DonoDaVila

  before_action :authorize_request
  before_action :set_dono, unless: :catalogo_do_mundo_novo?
  before_action :set_vila, only: [:show, :create, :update, :vestir, :tirar]
  before_action :set_sobrevivente, only: [:update, :vestir, :tirar]

  # a mesma régua da leitura do mundo (`GroupMundosController::LIMITE_POR_LEITURA`)
  LIMITE_POR_LEITURA = 50

  rescue_from Sobreviventes::Equipamento::Recusa do |e|
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  # GET /player/groups/:group_id/vila/sobrevivente → o da conta, ou nulo antes de criar
  def show
    sobrevivente = @vila.sobreviventes.find_by(user_id: @current_user.id)
    render json: { sobrevivente: sobrevivente&.para_api }, status: :ok
  end

  # POST /player/groups/:group_id/vila/sobrevivente → 201; 422 com as mensagens
  def create
    p = sobrevivente_params
    sobrevivente, erros = Sobreviventes::Cria.call(
      vila: @vila, user: @current_user, nome: p[:nome], raca: p[:raca], sub_raca: p[:sub_raca],
      atributos: p[:atributos] || {}, pericias: p[:pericias] || [], aparencia: p[:aparencia] || {},
      antecedente: p[:antecedente], bonus: p[:bonus] || {}, tracos_pessoais: p[:tracos] || {}, agora: Time.current,
    )
    return render json: { errors: erros }, status: :unprocessable_entity if erros

    render json: { sobrevivente: sobrevivente.para_api }, status: :created
  end

  # PATCH …/vila/sobrevivente { sobrevivente: { nome?, aparencia?, tracos? } } → 200; 422 com as mensagens. Só o que veio
  # muda; o nome uma vez nos 7 primeiros dias (`Sobreviventes::Edita`)
  def update
    p = sobrevivente_params
    sobrevivente, erros = Sobreviventes::Edita.call(
      sobrevivente: @sobrevivente, agora: Time.current,
      nome: p.key?(:nome) ? p[:nome] : nil, aparencia: p.key?(:aparencia) ? p[:aparencia] : nil,
      tracos: p.key?(:tracos) ? p[:tracos] : nil,
    )
    return render json: { errors: erros }, status: :unprocessable_entity if erros

    render json: { sobrevivente: sobrevivente.para_api }, status: :ok
  end

  # POST …/vila/sobrevivente/vestir { api_index, casa }
  def vestir
    Sobreviventes::Equipamento.vestir!(@sobrevivente, equipamento_params[:api_index], equipamento_params[:casa],
                                       minuto: minuto_do_mundo)
    responde_equipamento
  end

  # POST …/vila/sobrevivente/tirar { casa }
  def tirar
    Sobreviventes::Equipamento.tirar!(@sobrevivente, params.permit(:casa).require(:casa), minuto: minuto_do_mundo)
    responde_equipamento
  end

  # GET /player/groups/:group_id/vila/criacao → o que a tela de criação oferece: as raças com os traços, os antecedentes
  # (DD-112), a matriz, o bônus do antecedente (DD-116) e as perícias
  def criacao
    racas = Sobreviventes::Raca.catalogo
    antecedentes = Sobreviventes::Antecedente.catalogo
    render json: {
      racas: racas, antecedentes: antecedentes, matriz_padrao: Sobrevivente::MATRIZ_PADRAO,
      atributos: Sobrevivente::ATRIBUTOS, bonus_de_atributo: bonus_de_atributo,
      pericias: Sobrevivente::PERICIAS, pericias_na_criacao: Sobrevivente::PERICIAS_NA_CRIACAO,
      proficiencia: Sobrevivente::PROFICIENCIA, pv_base: Sobrevivente::PV_BASE,
      tracos_pessoais: Sobrevivente::TRACOS_PESSOAIS,
      meta: { total: racas.size, total_antecedentes: antecedentes.size },
    }, status: :ok
  end

  private

  # o catálogo sem dono: a criação do mundo novo, antes do servidor existir
  def catalogo_do_mundo_novo?
    action_name == 'criacao' && params[:servidor_id].blank? && params[:group_id].blank?
  end

  def set_sobrevivente
    @sobrevivente = @vila.sobreviventes.find_by(user_id: @current_user.id)
    return if @sobrevivente

    render json: { errors: 'crie o sobrevivente primeiro' }, status: :unprocessable_entity
  end

  def equipamento_params
    params.permit(:api_index, :casa).tap do |p|
      p.require(:api_index)
      p.require(:casa)
    end
  end

  # O minuto do mundo de agora para a tocha queimar (DD-186), com a agenda vencida alcançada antes (a tocha que já devia ter
  # apagado apaga antes). Sem relógio no grupo, nil: só a tocha pede o minuto, e ela recusa.
  def minuto_do_mundo
    mundo = @dono.mundo
    return nil unless mundo

    agora = Time.current
    Mundo::Avanca.call(mundo, agora: agora, limite: LIMITE_POR_LEITURA)
    @sobrevivente.reload
    mundo.reload.minuto_em(agora)
  end

  def responde_equipamento
    render json: { equipamento: Sobreviventes::Equipamento.para_api(@sobrevivente),
                   inventario: Sobreviventes::Inventario.para_api(@sobrevivente) }, status: :ok
  end

  def sobrevivente_params
    params.require(:sobrevivente).permit(
      :nome, :raca, :sub_raca, :antecedente, pericias: [], atributos: Sobrevivente::ATRIBUTOS, aparencia: {},
      bonus: [:modo, { atributos: [] }], tracos: Sobrevivente::TRACOS_PESSOAIS,
    )
  end

  # os modos do bônus e o teto (o PHB 2024, DD-116)
  def bonus_de_atributo
    { modos: Sobreviventes::Antecedente::MODOS.keys, teto: Sobreviventes::Antecedente::TETO }
  end
end
