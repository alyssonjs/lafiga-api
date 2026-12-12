# frozen_string_literal: true

# O CLIMA da vila do grupo (L1.9; `sobrevivencia.md` §4.13 e §4.14): o que vale agora (a chuva, o vento forte, o tipo),
# o que isso faz nas tarefas (L2.x; ninguém consome ainda), o próximo episódio e os dois dias pela semente (hoje e
# amanhã, das 4h às 4h). Sem tela ainda: o `ChuvaNaTela` e as cenas leem daqui.
#
# Como o acampamento: garante o clima de hoje e de amanhã na agenda (idempotente) e ANTES alcança a agenda vencida
# (o episódio em curso que acabou de se marcar vale na resposta). Pede que a conta participe da vila; o sobrevivente não
# é preciso.
#
# → { clima: { … }, agenda: { processados, em_dia } } — o `agenda` é o do `GroupMundosController`: `em_dia` falso =
# ficou agenda vencida para depois (o limite da leitura, ou outro avanço com o mundo nas mãos), e o `clima` pode estar
# para trás (a leitura seguinte o alcança).
class Api::V1::Player::GroupClimaController < ApplicationController
  include DonoDaVila

  # a mesma régua da leitura do mundo (`GroupMundosController::LIMITE_POR_LEITURA`)
  LIMITE_POR_LEITURA = 50

  before_action :authorize_request
  before_action :set_dono
  before_action :set_vila
  before_action :set_mundo

  # GET /player/groups/:group_id/vila/clima
  def show
    agora = Time.current
    minuto = @mundo.minuto_em(agora)
    Mundo::Agenda::Clima.garante!(@mundo, @vila, minuto)
    avanco = Mundo::Avanca.call(@mundo, agora: agora, limite: LIMITE_POR_LEITURA)
    render json: { clima: Mundo::Agenda::Clima.previsao(@mundo, @vila.reload, minuto),
                   agenda: { processados: avanco.processados, em_dia: avanco.em_dia } }
  end

end
