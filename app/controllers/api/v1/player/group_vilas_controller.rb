# frozen_string_literal: true

# A vila do grupo (L1.7, só o servidor; DD-51) ou do servidor do jogo (o resto do DD-138, `DonoDaVila`): ler quem está
# nela e entrar. Só quem é do dono (`Group#member?`, `Servidor#membro?`); fora dele, 404, como o `GroupMundosController`.
class Api::V1::Player::GroupVilasController < ApplicationController
  include DonoDaVila

  before_action :authorize_request
  before_action :set_dono

  # GET /player/groups/:group_id/vila → a vila (nula antes da primeira entrada), se a conta participa e o sobrevivente dela
  def show
    vila = @dono.vila
    corpo = {
      vila: vila&.para_api,
      participante: vila&.participante?(@current_user) || false,
      sobrevivente: vila&.sobreviventes&.find_by(user_id: @current_user.id)&.para_api,
    }
    # a paliçada em volta da vila da coluna (R4): o anel fecha? e por onde escapa; a chave só vem com a vila da coluna
    mapa_da_vila = Sobreviventes::Palicada.mapa_da_vila(vila)
    palicada = Sobreviventes::Palicada.da_vila(mapa_da_vila)
    corpo[:palicada] = palicada if palicada
    # a onda da 1ª defesa (R5): aguardando | em_curso | vencida | perdida, e os minutos de jogo; a chave só vem com a vila da coluna
    defesa = Sobreviventes::Defesa.para_api(mapa_da_vila)
    corpo[:defesa] = defesa if defesa
    # a classe (R6): a escolha está aberta? (a defesa vencida e a classe por escolher) e a prova da arma de quem pergunta; o
    # catálogo inteiro vem de `GET …/vila/classe`
    meu = vila&.sobreviventes&.find_by(user_id: @current_user.id)
    if meu
      estado = Sobreviventes::Classe.estado(meu)
      corpo[:classe_aberta] = estado[:aberta]
      prova = Sobreviventes::ProvaDaArma.para_api(mapa_da_vila, meu)
      corpo[:prova_da_arma] = prova if prova
    end
    render json: corpo, status: :ok
  end

  # POST /player/groups/:group_id/vila/entrar → 201 na primeira vez, 200 se já estava, 422 com a vila cheia
  def entrar
    dono = @dono.is_a?(Servidor) ? { servidor: @dono } : { group: @dono }
    participante, criado, erro = Vilas::Entra.call(user: @current_user, **dono)
    return render json: { errors: erro }, status: :unprocessable_entity if erro

    render json: { vila: participante.vila.para_api, participante: true }, status: criado ? :created : :ok
  end

end
