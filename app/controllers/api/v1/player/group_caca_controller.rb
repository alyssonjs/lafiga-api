# frozen_string_literal: true

# A caça da vila: o bicho do bloco, o ataque e o espólio. A agenda vencida corre antes da ação.
class Api::V1::Player::GroupCacaController < ApplicationController
  include DonoDaVila

  LIMITE_POR_LEITURA = 50

  before_action :authorize_request
  before_action :set_dono
  before_action :set_vila
  before_action :set_mundo
  before_action :set_sobrevivente
  before_action :garante_o_catalogo
  before_action :alcanca_o_mundo
  before_action :exige_de_pe, only: %i[espantar atacar esfolar abate rastreia fareja conjura encontro desfecho]
  before_action :set_mapa, except: [:saque, :levar, :vitoria, :volta]
  # (C6.3, doc 52 §9.8) a Amizade, o desfecho e o abate avisam os outros do servidor: "releia estes blocos e o tutorial da caça"
  # (Fable 2ª #9) abrir o encontro e atacar apagam a amizade do grupo: também avisam (`encontro`, `ataque`)
  after_action(only: %i[conjura desfecho abate esfolar encontro atacar]) { publica_a_caca }

  rescue_from Sobreviventes::Caca::Recusa, Sobreviventes::SaqueDoCombate::Recusa do |e|
    render json: { errors: e.message }, status: :unprocessable_entity
  end

  # (doc 54 S5c) o aparelho antigo, depois que outro retomou a luta
  rescue_from Sobreviventes::EncontroDaCaca::Conflito do |e|
    render json: { errors: e.message }, status: :conflict
  end

  rescue_from Sobreviventes::SaqueDoCombate::FichaNaoAchada do |e|
    render json: { errors: e.message }, status: :not_found
  end

  # (doc 52 C5) a ficha que rola/conjura é do usuário (ou ele é DM); senão 403
  rescue_from Sobreviventes::Patrulheiro::FichaNaoAchada do |e|
    render json: { errors: e.message }, status: :forbidden
  end

  def espantar
    feito = Sobreviventes::CacaNoMundo.espanta!(@sobrevivente, mapa: @mapa, **alvo, minuto: @minuto,
                                                               ator: @current_user, agora: @agora)
    render json: feito, status: :ok
  end

  # (doc 52 C3) o encontro por turnos: `encontro` trava o bicho e o bando; `desfecho` recebe o resultado da luta do cliente
  def encontro
    feito = Sobreviventes::EncontroDaCaca.abre!(@sobrevivente, mapa: @mapa, **alvo, minuto: @minuto, agora: @agora,
                                                               mundo: @mundo, ator: @current_user)
    render json: feito, status: :ok
  end

  def desfecho
    feito = Sobreviventes::EncontroDaCaca.fecha!(@sobrevivente, mapa: @mapa, encontro_id: params.require(:encontro_id),
                                                                bichos: desfechos, rodadas: inteiro_de(:rodadas),
                                                                pv_do_heroi: inteiro_de(:pv_do_heroi), minuto: @minuto,
                                                                agora: @agora, mundo: @mundo, ator: @current_user,
                                                                sessao: params[:sessao].to_i)
    render json: feito, status: :ok
  end

  # (doc 54 S5c) o pulso da luta: renova a trava e guarda o PV do herói e o estado da luta (de pé ou caído)
  def renova
    feito = Sobreviventes::EncontroDaCaca.renova!(@sobrevivente, mapa: @mapa, encontro_id: params.require(:encontro_id),
                                                                 sessao: inteiro_de(:sessao), pv_do_heroi: inteiro_de(:pv_do_heroi),
                                                                 luta: luta_do_pulso, **celula_do_heroi, agora: @agora,
                                                                 ator: @current_user, mw5: params[:mw5].presence&.to_s)
    render json: feito, status: :ok
  end

  # (doc 54 S5c) a volta, na carga do mundo: a luta viva para retomar, a vencida (o herói volta à fogueira) ou nada
  def volta
    feito = Sobreviventes::EncontroDaCaca.volta!(@sobrevivente, minuto: @minuto, agora: @agora, mundo: @mundo,
                                                                ator: @current_user)
    render json: feito, status: :ok
  end

  def atacar
    # `modo`: golpe | arremesso | tiro (o arco curto) | truque (`truque: raio-de-fogo`, só do mago)
    feito = Sobreviventes::CacaNoMundo.ataca!(@sobrevivente, mapa: @mapa, **alvo, modo: params[:modo],
                                                              minuto: @minuto, mundo: @mundo, agora: @agora,
                                                              ator: @current_user, truque: params[:truque].presence)
    render json: feito.merge(inventario: inventario_para_api,
                             equipamento: Sobreviventes::Equipamento.para_api(@sobrevivente)), status: :ok
  end

  # (doc 52 C4) o abate da carcaça: { ...alvo, acao: carnear | esfolar | veneno | trofeu } → { abate: {...}, inventario: }
  def abate
    feito = Sobreviventes::CacaNoMundo.abate!(@sobrevivente, mapa: @mapa, **alvo, acao: params.require(:acao).to_s,
                                                             minuto: @minuto, mundo: @mundo, ator: @current_user)
    render json: feito.merge(inventario: inventario_para_api), status: :ok
  end

  # a rota antiga: o mesmo que `abate` com `acao: esfolar`
  def esfolar
    feito = Sobreviventes::CacaNoMundo.abate!(@sobrevivente, mapa: @mapa, **alvo, acao: 'esfolar', minuto: @minuto,
                                                             mundo: @mundo, ator: @current_user)
    render json: feito.merge(inventario: inventario_para_api), status: :ok
  end

  # (doc 52 C2) o teste de Sobrevivência que acha as pegadas perto; `luz` (o herói leva tocha) é do cliente.
  # (C5) `sheet_id` (opcional): quem rola é a ficha (Explorador Natural, Inimigo Favorito, Marca); a resposta ganha `leitura`
  def rastreia
    feito = Sobreviventes::RastroNoMundo.rastreia!(@sobrevivente, mapa: @mapa, **celula_do_heroi, minuto: @minuto, mundo: @mundo,
                                                                  luz: params[:luz].to_s == 'true', ator: @current_user,
                                                                  ficha: ficha_lida)
    render json: feito, status: :ok
  end

  # (doc 52 C2) o teste de Percepção que fareja o bicho à vista (a chuva apaga o cheiro)
  def fareja
    feito = Sobreviventes::RastroNoMundo.fareja!(@sobrevivente, mapa: @mapa, **celula_do_heroi, minuto: @minuto, mundo: @mundo,
                                                                ator: @current_user, ficha: ficha_lida)
    render json: feito, status: :ok
  end

  # (doc 52 C5) as magias da caça do Patrulheiro: { sheet_id, magia: marca|passos|amizade|falar|localizar, circulo, col, lin,
  # alvo (id do bicho), alvos (C6.1: os bichos a mais da Amizade num círculo alto), especie } → { conjura: {...}, magias: { marca,
  # passos, amizade, gastos } } (a caça não escreve na ficha da mesa)
  # `mover: true` com `magia: marca` e `alvo` (o NOVO bicho; sem `circulo`): move a Marca quando o marcado caiu, sem gastar espaço
  # → { conjura: { magia: 'marca', mover: true, alvo, especie, ate_min }, magias: {...} }
  def conjura
    sheet = ficha_amarrada!(params.require(:sheet_id))
    if params[:mover].to_s == 'true'
      raise Sobreviventes::Caca::Recusa, 'só a Marca do Caçador se move' unless params[:magia].to_s == 'marca'

      feito = Sobreviventes::MagiaDaCaca.move_a_marca!(@sobrevivente, ficha_lida: Sobreviventes::Patrulheiro.le(sheet, com_magias: true),
                                                                      **celula_do_heroi, alvo: params[:alvo], mapa: @mapa, minuto: @minuto)
      return render json: feito.merge(magias: Sobreviventes::MagiaDaCaca.ativas(@sobrevivente.reload, @minuto)), status: :ok
    end
    feito = Sobreviventes::MagiaDaCaca.conjura!(@sobrevivente, ficha_lida: Sobreviventes::Patrulheiro.le(sheet, com_magias: true), sheet: sheet,
                                                               magia: params.require(:magia), circulo: params.require(:circulo),
                                                               **celula_do_heroi, alvo: params[:alvo], especie: params[:especie],
                                                               alvos: params.permit(alvos: []).fetch(:alvos, nil), encontro_id: params[:encontro_id].presence&.to_s,
                                                               pv_do_heroi: params[:pv_do_heroi].present? ? inteiro_de(:pv_do_heroi) : nil,
                                                               sessao: params[:sessao].present? ? inteiro_de(:sessao) : nil,
                                                               mapa: @mapa, minuto: @minuto, mundo: @mundo, ator: @current_user)
    render json: feito.merge(magias: Sobreviventes::MagiaDaCaca.ativas(@sobrevivente.reload, @minuto)), status: :ok
  end

  # Fora da produção: põe um bicho numa célula livre, para testar antes da semeadura do chão.
  def por
    feito = MapaBloco.transaction do
      Sobreviventes::CacaNoMundo.poe!(@mapa, col: inteiro(:col), lin: inteiro(:lin),
                                             especie: params.require(:especie), ator: @current_user)
    end
    render json: feito, status: :created
  end

  # Fora da produção (RC-33): o saque do cadáver do combate por turnos. `saque` olha (os dados do servidor, sem gravar);
  # `levar` grava o selo e põe na mochila o item `api_index` ou, sem ele, tudo o que resta.
  def saque
    render json: { saque: Sobreviventes::SaqueDoCombate.olha(@sobrevivente, **cadaver) }, status: :ok
  end

  def levar
    feito = Sobreviventes::SaqueDoCombate.leva!(@sobrevivente, **cadaver, api_index: params[:api_index].presence)
    render json: { saque: feito, inventario: inventario_para_api }, status: :created
  end

  # Fora da produção (RC-33): o XP da vitória na ficha do jogador, uma vez por encontro.
  def vitoria
    mortas = params.permit(mortas: %i[id especie]).fetch(:mortas, nil)&.map(&:to_h)
    feito = Sobreviventes::SaqueDoCombate.vitoria!(@sobrevivente, ator: @current_user, encontro: params.require(:encontro),
                                                                  mortas: mortas, sheet_id: params.require(:sheet_id))
    render json: { vitoria: feito }, status: :created
  end

  private

  # (C6.3) o evento LEVE `caca`: só o que reler (os blocos e a ação), nunca o resultado do TR nem o PV; o `after_action` só
  # roda se deu certo e não repete o do mesmo `X-Comando`
  def publica_a_caca
    return unless response.successful?
    return if response.headers['X-Comando-Repetido']

    acao = action_name == 'atacar' ? 'ataque' : action_name
    publica_evento('caca', { acao: acao, battle_map_id: @mapa&.id, blocos: blocos_da_caca, sob: @sobrevivente&.id }.compact)
  rescue StandardError => e # (Fable 2ª #3) Redis/Cable fora não pode virar 500 numa ação já gravada
    Rails.logger.warn("[C6.3] evento da caça não publicado: #{e.class}: #{e.message}")
  end

  # os blocos [bc, bl] que mudaram: o do abate (a célula do alvo), os dos bichos do desfecho (onde caíram) e os dos domados
  def blocos_da_caca
    lado = MapaBloco::LADO
    case action_name
    when 'abate', 'esfolar', 'encontro', 'atacar' then [[params[:bc].to_i, params[:bl].to_i]]
    when 'desfecho'
      Array(JSON.parse(response.body)['bichos']).filter_map { |b| [b['col'].to_i.div(lado), b['lin'].to_i.div(lado)] if b['col'] && b['lin'] }.uniq
    else
      ids = ([params[:alvo]] + Array(params[:alvos])).map(&:to_s).reject(&:blank?).uniq
      ids.flat_map { |id| @mapa.mapa_blocos.where('objetos @> ?', [{ 'id' => id }].to_json).pluck(:bc, :bl) }.uniq
    end.first(24)
  end

  def cadaver
    { encontro: params.require(:encontro), criatura_id: params.require(:criatura_id), especie: params.require(:especie) }
  end

  def alvo
    { bc: inteiro(:bc), bl: inteiro(:bl), objeto_id: params.require(:objeto_id),
      col: inteiro(:col), lin: inteiro(:lin) }
  end

  def desfechos
    # (doc 54 S5b) a lista vazia é a FUGA ao sair do lugar: todos os bichos do encontro destravam onde estão
    lista = params[:bichos] == [] ? [] : params.permit(bichos: %i[id desfecho pv col lin]).fetch(:bichos, nil)
    raise Sobreviventes::Caca::Recusa, 'bichos deve ser uma lista' unless lista.is_a?(Array)

    lista.map { |b| b.to_h.symbolize_keys }
  end

  # o estado da luta é do cliente (o servidor só guarda e devolve, até 12 KB)
  def luta_do_pulso
    luta = params[:luta]
    raise Sobreviventes::Caca::Recusa, 'luta deve ser um objeto' unless luta.is_a?(ActionController::Parameters)

    luta.to_unsafe_h
  end

  def inteiro_de(nome)
    valor = params.require(nome)
    raise Sobreviventes::Caca::Recusa, "#{nome} deve ser um inteiro" unless valor.is_a?(Integer) || valor.to_s.match?(/\A\d+\z/)

    valor.to_i
  end

  # a ficha lida do `sheet_id` (doc 52 C5); nil sem o parâmetro (o Sobrevivente rola, como na C2). Só lê: quem amarra é a conjura
  def ficha_lida
    return nil if params[:sheet_id].blank?

    Sobreviventes::Patrulheiro.le(Sobreviventes::Patrulheiro.ficha!(@current_user, params[:sheet_id]))
  end

  # a ficha do usuário, amarrada ao sobrevivente na 1ª conjura (422 se ele já conjura com outra; solta no descanso longo do jogo)
  def ficha_amarrada!(sheet_id)
    Sobreviventes::Patrulheiro.amarra!(@sobrevivente, Sobreviventes::Patrulheiro.ficha!(@current_user, sheet_id))
  end

  def celula_do_heroi
    { col: inteiro(:col), lin: inteiro(:lin) }
  end

  def inventario_para_api
    Sobreviventes::Inventario.para_api(@sobrevivente.reload, minuto: @minuto)
  end

  def inteiro(nome)
    texto = params.require(nome).to_s
    raise Sobreviventes::Caca::Recusa, "#{nome} deve ser um inteiro a partir de 0" unless texto.match?(/\A\d+\z/)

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

  def set_mapa
    @mapa = mapas_em_blocos.find_by(id: params[:battle_map_id])
    render json: { errors: 'Not found' }, status: :not_found unless @mapa
  end

  def alcanca_o_mundo
    @agora = Time.current
    Mundo::Avanca.call(@mundo, agora: @agora, limite: LIMITE_POR_LEITURA)
    @minuto = @mundo.reload.minuto_em(@agora)
    @sobrevivente.reload
  end
end
