# frozen_string_literal: true

# A SAÚDE do sobrevivente da conta na vila do grupo (L1.14, `sobrevivencia.md` §4.7 e §4.8): ler, estabilizar quem caiu,
# recolher um corpo e o descanso curto; o dano e a cura só fora da produção (o combate é da Fase 4).
#
# Antes de agir, alcança a agenda vencida do mundo (como a leitura do mundo): o teste contra a morte, o despertar e a
# volta que já deviam ter corrido correm antes. Toda ação pede que a conta participe da vila e tenha sobrevivente; o
# minuto de jogo é o do relógio do grupo no "agora" desta requisição. A recusa da regra é 422 com a mensagem.
class Api::V1::Player::GroupSaudeController < ApplicationController
  include DonoDaVila

  # a mesma régua da leitura do mundo (`GroupMundosController::LIMITE_POR_LEITURA`)
  LIMITE_POR_LEITURA = 50

  before_action :authorize_request
  before_action :set_dono
  before_action :set_vila
  before_action :set_mundo
  before_action :set_sobrevivente
  before_action :alcanca_o_mundo

  rescue_from Sobreviventes::Saude::Recusa do |e|
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  # GET /player/groups/:group_id/vila/saude → a minha saúde e os corpos da vila (quem morreu e deixou itens)
  def show
    render json: { saude: Sobreviventes::Saude.para_api(@sobrevivente), corpos: corpos_da_vila }, status: :ok
  end

  # POST /player/groups/:group_id/vila/saude/estabilizar { sobrevivente_id } → a rolagem da Medicina e a saúde do alvo
  def estabilizar
    alvo = outro_da_vila
    rolagem, sucesso = Sobreviventes::Saude.estabiliza_o_outro!(alvo, ajudante: @sobrevivente, minuto: @minuto,
                                                                       mundo: @mundo)
    render json: {
      estabilizou: sucesso, rolagem: rolagem_para_api(rolagem), saude: Sobreviventes::Saude.para_api(alvo.reload),
    }, status: :ok
  end

  # POST /player/groups/:group_id/vila/saude/recolher { sobrevivente_id } → os itens recolhidos do corpo (o meu ou de
  # outro da vila)
  def recolher
    dono = params[:sobrevivente_id].present? ? outro_da_vila(permite_eu: true) : @sobrevivente
    itens = Sobreviventes::Saude.recolhe_o_corpo!(dono, por: @sobrevivente)
    render json: { itens: itens, saude: Sobreviventes::Saude.para_api(@sobrevivente.reload), meta: { total: itens.size } },
           status: :ok
  end

  # POST /player/groups/:group_id/vila/saude/descanso_curto { dados } → as curas e as rolagens dos dados de vida
  def descanso_curto
    # a trava do sobrevivente: o salvar na fogueira do fim do descanso (doc 54 S5a) não corre com um "Salvar aqui" ao lado
    conta, rolagens = @sobrevivente.with_lock do
      Sobreviventes::Saude.descansa_curto!(@sobrevivente, dados: inteiro(:dados), minuto: @minuto)
    end
    render json: {
      descanso_curto: conta, rolagens: rolagens.map { |r| rolagem_para_api(r) },
      saude: Sobreviventes::Saude.para_api(@sobrevivente.reload),
    }, status: :ok
  end

  # POST /player/groups/:group_id/vila/saude/dano { dano, critico } → SÓ FORA DA PRODUÇÃO (a rota nem existe nela)
  def dano
    conta = Sobreviventes::Saude.sofre_dano!(@sobrevivente, dano: inteiro(:dano), critico: params[:critico] == true ||
                                             params[:critico] == 'true', minuto: @minuto, mundo: @mundo)
    render json: { dano: conta, saude: Sobreviventes::Saude.para_api(@sobrevivente.reload) }, status: :ok
  end

  # POST /player/groups/:group_id/vila/saude/cura { cura } → SÓ FORA DA PRODUÇÃO
  def cura
    conta = Sobreviventes::Saude.cura!(@sobrevivente, cura: inteiro(:cura))
    render json: { cura: conta, saude: Sobreviventes::Saude.para_api(@sobrevivente.reload) }, status: :ok
  end

  private

  def set_sobrevivente
    @sobrevivente = @vila.sobreviventes.find_by(user_id: @current_user.id)
    return if @sobrevivente

    render json: { errors: 'crie o sobrevivente primeiro' }, status: :unprocessable_entity
  end

  # a agenda vencida corre antes da ação; a morte de quem só passou pelo `morre!` ganha a volta (a rede)
  def alcanca_o_mundo
    agora = Time.current
    Mundo::Avanca.call(@mundo, agora: agora, limite: LIMITE_POR_LEITURA)
    @minuto = @mundo.reload.minuto_em(agora)
    @sobrevivente.reload
    Sobreviventes::Saude.marca_a_volta!(@sobrevivente, mundo: @mundo)
  end

  def outro_da_vila(permite_eu: false)
    id = params.require(:sobrevivente_id)
    alvo = @vila.sobreviventes.find_by(id: id)
    raise Sobreviventes::Saude::Recusa, 'o sobrevivente não é desta vila' unless alvo
    raise Sobreviventes::Saude::Recusa, 'escolha outro sobrevivente' if alvo.id == @sobrevivente.id && !permite_eu

    alvo
  end

  def inteiro(nome)
    valor = params.require(nome)
    texto = valor.to_s
    raise Sobreviventes::Saude::Recusa, "#{nome} deve ser um inteiro" unless texto.match?(/\A-?\d+\z/)

    texto.to_i
  end

  def corpos_da_vila
    @vila.sobreviventes.where.not(morto_em: nil).order(:id).select { |s| Sobreviventes::Saude.corpo?(s) }.map do |s|
      { sobrevivente_id: s.id, nome: s.nome, estado: Sobreviventes::Saude.estado(s) }
        .merge(Sobreviventes::Saude.corpo_para_api(s))
    end
  end

  def rolagem_para_api(rolagem)
    {
      chave: rolagem.chave, expressao: rolagem.expressao, total: rolagem.total, dados: rolagem.dados,
      detalhe: rolagem.detalhe,
    }
  end
end
