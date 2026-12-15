# frozen_string_literal: true

## ServidorPresencaChannel
##
## A PRESENÇA no mundo do servidor (o L1.8 "Juntos no mapa", DD-155): as contas do servidor se veem andando. O cliente assina
##
##   { channel: 'ServidorPresencaChannel', servidor_id: <id>, token: '<jwt>' }
##
## e manda `perform('mover', { x, y, d, q })` (o pé em px do mundo, a direção e o quadro do andar) quando muda e a cada ~2 s
## (o "ainda estou aqui"). Auth do `ServidorMapaChannel`: JWT + revogação, só o dono e os participantes. Nada se grava: o
## canal só repassa, com o perfil de quem andou (o nome e a aparência do sobrevivente na vila do servidor; sem ele, o nome da
## conta e a aparência padrão). A posição do acampamento (as regras da fogueira e do abrigo) segue no REST de 2 s.
## 17/10: o cliente diz com que VISUAL se desenha (`perform('aparencia', { custom, classe, subclasse, equipamento })`: a
## customização LPC, a classe e os itens equipados do personagem escolhido); ele entra no perfil, limpo e com teto de tamanho.
## 04/12 (doc 28, M1): o `mover` leva `s` (a sequência: o repetido ou fora de ordem cai) e `t` (o relógio de quem mandou, para o
## buffer de interpolação de quem vê) e sai com `salto: true` quando andou mais do que dá no tempo (a porta, o renascer, ou um
## bug: quem vê teleporta em vez de deslizar através das paredes). Sem colisão no servidor, não há correção ao dono (o
## rubber band do DST): isso fica para quando o servidor mandar no andar. `ping` devolve o `t` só a quem pingou (o medidor).
## 04/12 (doc 28, MA): a assinatura leva `mapa` opcional (`area:<id>`, uma área do builder): o stream é um por mapa, e quem está
## numa área só vê quem está nela. Sem `mapa` (ou `mundo`), o stream de sempre: o mundo do servidor.
## 15/12 (estudo "Dimraeth - Rede e multiplayer", M-02 e M-03): quem assina recebe `presentes` (a última amostra e o perfil
## de cada conta que andou nos últimos `PRESENCA_VIVA_S`; antes, só via os outros no próximo `mover`, até 2 s). O
## `jogador_moveu` sai ENXUTO (`user_id` e o andar): o perfil vai uma vez, no `jogador_perfil` da entrada e quando o visual
## muda (antes ia inteiro em cada `moveu`, ~18,6 kB/s por cliente com 5 contas). A amostra e o perfil moram no
## `Servidores::Eventos::Armazem` (o Redis), um hash por mapa e um perfil por conta.
class ServidorPresencaChannel < ApplicationCable::Channel
  # ~20 por segundo por conta (o cliente manda ~10): o resto cai calado
  LIMITE_POR_MINUTO = 1_200
  # o visual: até 60 por minuto, a customização até 8 kB, até 16 itens equipados (2 kB cada) com os campos que a folha
  # LPC lê (`lpcEquipamento.ts`, `lpcConjuntos.ts`)
  LIMITE_DO_VISUAL_POR_MINUTO = 60
  BYTES_DA_CUSTOMIZACAO = 8_192
  ITENS_DO_VISUAL = 16
  BYTES_DO_ITEM = 2_048
  # o andar mais rápido do jogo (4 células/s no combate, `VELOCIDADE_DO_PERSONAGEM`) com folga para a corrida e a pressa
  # (×2), mais uma folga fixa de 4 células (o rubber band do DST) para o atraso entre envios
  PX_POR_SEGUNDO = 4 * 32 * 2
  FOLGA_PX = 4 * 32
  LIMITE_DO_PING_POR_MINUTO = 60
  # (doc 28, MW2) o GESTO: o que a conta fez (comer, coletar, conjurar…) para os outros verem; até 60 por minuto
  LIMITE_DO_GESTO_POR_MINUTO = 60
  GESTOS = %w[comer beber coletar cavar pegar_agua acender apagar alimentar colocar abrir conjurar atacar fabricar dar
              depositar retirar colher dormir acordar acenar].freeze
  # o mapa da assinatura: `mundo` ou `area:<id>` (o id das áreas do builder)
  MAPA_DE_AREA = /\Aarea:[a-z0-9][a-z0-9-]{0,63}\z/
  # (M-02) a amostra de quem andou vale por isto no `presentes` (o "ainda estou aqui" é de 2 s; o cliente some calado em 6 s)
  PRESENCA_VIVA_S = 8
  # e o hash do mapa e o perfil guardado duram isto sem ninguém andar
  VALIDADE_DO_GUARDADO_S = 120
  PRESENTES_NO_MAXIMO = 32
  CAMPOS_DO_ITEM = %w[id refId name category slot equipped quantity usingTwoHands weaponSubCategory magical lpcPecas lpcCores].freeze

  def self.stream_name(servidor_or_id, mapa = nil)
    id = servidor_or_id.respond_to?(:id) ? servidor_or_id.id : servidor_or_id
    mapa.nil? || mapa == 'mundo' ? "servidor_presenca_#{id}" : "servidor_presenca_#{id}:#{mapa}"
  end

  # `mundo` (sem nada) ou a área válida; o resto recusa a assinatura
  def self.mapa_de(valor)
    return 'mundo' if valor.nil? || valor == '' || valor == 'mundo'

    valor.is_a?(String) && MAPA_DE_AREA.match?(valor) ? valor : nil
  end

  def subscribed
    @current_user = authenticate_token(params[:token].to_s)
    servidor = @current_user && Servidor.find_by(id: params[:servidor_id])
    @mapa = self.class.mapa_de(params[:mapa])
    unless @mapa && servidor&.membro?(@current_user)
      trace_realtime(
        stage: 'subscription_rejected', domain: 'servidor_presenca', outcome: 'rejected',
        aggregate_type: 'servidor', aggregate_id: params[:servidor_id],
        error_class: @current_user ? (@mapa ? 'authorization_failed' : 'invalid_map') : 'authentication_failed'
      )
      reject and return
    end

    @servidor = servidor
    @perfil = perfil_de(servidor, @current_user)
    stream_from self.class.stream_name(servidor, @mapa)
    # só para quem assinou: quem sou eu (o cliente não desenha a si mesmo) e quem já está no mapa (M-02)
    transmit({ event: 'eu', payload: { user_id: @current_user.id } })
    transmit({ event: 'presentes', payload: { contas: presentes } })
    publica_o_perfil
    trace_realtime(
      stage: 'subscription_confirmed', domain: 'servidor_presenca', outcome: 'succeeded',
      aggregate_type: 'servidor', aggregate_id: servidor.id
    )
  end

  def unsubscribed
    return unless @servidor && @current_user

    Servidores::Eventos::Armazem.hdel(chave_dos_andares, @current_user.id)
    ActionCable.server.broadcast(self.class.stream_name(@servidor, @mapa), envelope('jogador_saiu', { user_id: @current_user.id }))
  end

  def mover(data)
    return unless @servidor && @current_user
    return unless SessionFeed::RateLimit.allow?(@current_user.id, "servidor-#{@servidor.id}", bucket: 'presenca', limit: LIMITE_POR_MINUTO)

    x = numero(data['x'], largura)
    y = numero(data['y'], altura)
    return if x.nil? || y.nil?

    # a direção do quadro do LPC: 0 cima, 1 esquerda, 2 baixo, 3 direita
    s = data['s'].is_a?(Integer) && data['s'].positive? ? data['s'] : nil
    return if s && @ultima_sequencia && s <= @ultima_sequencia

    @ultima_sequencia = s if s
    d = data['d'].is_a?(Integer) && data['d'].between?(0, 3) ? data['d'] : 2
    q = data['q'].is_a?(Numeric) ? data['q'].to_i.clamp(0, 63) : 0
    andar = { x: x, y: y, d: d, q: q }
    andar[:s] = s if s
    andar[:t] = data['t'].round if data['t'].is_a?(Numeric) && data['t'].to_f.finite?
    andar[:salto] = true if salto?(x, y)
    guarda_o_andar(andar)
    ActionCable.server.broadcast(self.class.stream_name(@servidor, @mapa), envelope('jogador_moveu', { user_id: @current_user.id }.merge(andar)))
  end

  def ping(data)
    return unless @servidor && @current_user
    return unless data['t'].is_a?(Numeric) && data['t'].to_f.finite?
    return unless SessionFeed::RateLimit.allow?(@current_user.id, "servidor-#{@servidor.id}", bucket: 'presenca-ping', limit: LIMITE_DO_PING_POR_MINUTO)

    # `s`: a hora do servidor (ms), para a tela acertar o desvio do relógio (M-09)
    transmit({ event: 'pong', payload: { t: data['t'], s: (Time.current.to_f * 1000).round } })
  end

  def aparencia(data)
    return unless @servidor && @current_user
    return unless SessionFeed::RateLimit.allow?(@current_user.id, "servidor-#{@servidor.id}", bucket: 'presenca-visual', limit: LIMITE_DO_VISUAL_POR_MINUTO)

    novo = @perfil.merge(visual_de(data))
    return if novo == @perfil

    @perfil = novo
    publica_o_perfil
  end

  # (doc 28, MW2) `perform('acao', { tipo, alvo })`: o gesto vai para quem está no mesmo mapa (o `jogador_agiu`). O efeito
  # de verdade sai pelo evento do POST (`ServidorEventosChannel`); este é só o que se vê o outro fazer.
  def acao(data)
    return unless @servidor && @current_user
    return unless GESTOS.include?(data['tipo'])
    return unless SessionFeed::RateLimit.allow?(@current_user.id, "servidor-#{@servidor.id}", bucket: 'presenca-gesto', limit: LIMITE_DO_GESTO_POR_MINUTO)

    gesto = { user_id: @current_user.id, nome: @perfil[:nome], tipo: data['tipo'], alvo: texto(data['alvo'].to_s.presence) }
    ActionCable.server.broadcast(self.class.stream_name(@servidor, @mapa), envelope('jogador_agiu', gesto))
  end

  private

  # (M-02/M-03) o perfil vai a todos do mapa (a quem chega depois, pelo `presentes`) e fica guardado
  def publica_o_perfil
    Servidores::Eventos::Armazem.set(chave_do_perfil(@current_user.id), @perfil.to_json, ex: VALIDADE_DO_GUARDADO_S)
    ActionCable.server.broadcast(self.class.stream_name(@servidor, @mapa), envelope('jogador_perfil', @perfil))
  end

  def guarda_o_andar(andar)
    agora = Time.current.to_f
    Servidores::Eventos::Armazem.hset(chave_dos_andares, @current_user.id, andar.except(:salto).merge(em: agora).to_json, ex: VALIDADE_DO_GUARDADO_S)
    # o perfil guardado vence junto com o hash; renova de tanto em tanto (não a cada passo: o perfil pode ter ~40 kB)
    return if @perfil_renovado_em && agora - @perfil_renovado_em < VALIDADE_DO_GUARDADO_S / 2

    @perfil_renovado_em = agora
    Servidores::Eventos::Armazem.set(chave_do_perfil(@current_user.id), @perfil.to_json, ex: VALIDADE_DO_GUARDADO_S)
  end

  # quem andou há pouco neste mapa (menos eu): o perfil guardado de cada um com a última amostra
  def presentes
    agora = Time.current.to_f
    andares = Servidores::Eventos::Armazem.hgetall(chave_dos_andares).filter_map do |user_id, bruto|
      next if user_id.to_i == @current_user.id

      andar = JSON.parse(bruto)
      andar.merge('user_id' => user_id.to_i) if andar.is_a?(Hash) && agora - andar['em'].to_f <= PRESENCA_VIVA_S && andar['x'].is_a?(Numeric) && andar['y'].is_a?(Numeric)
    rescue JSON::ParserError
      nil
    end
    andares.max_by(PRESENTES_NO_MAXIMO) { |a| a['em'].to_f }.filter_map do |andar|
      user_id = andar['user_id'].to_i
      perfil = Servidores::Eventos::Armazem.get(chave_do_perfil(user_id))
      perfil = perfil ? JSON.parse(perfil) : { 'user_id' => user_id }
      perfil.merge(andar.except('em'))
    rescue JSON::ParserError
      nil
    end
  end

  def chave_dos_andares = "servidor_presenca/#{@servidor.id}/#{@mapa}/andares"
  def chave_do_perfil(user_id) = "servidor_presenca/#{@servidor.id}/#{@mapa}/perfil/#{user_id}"

  # andou mais do que dá desde o último envio aceito? (o primeiro nunca é salto)
  def salto?(x, y)
    agora = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    anterior = @ultimo_andar
    @ultimo_andar = [x, y, agora]
    return false unless anterior

    Math.hypot(x - anterior[0], y - anterior[1]) > PX_POR_SEGUNDO * (agora - anterior[2]) + FOLGA_PX
  end

  # o visual que o cliente mandou, limpo: a customização (um hash pequeno), a classe, a subclasse e os itens equipados
  # (`equipamento` nil = o personagem sem ficha de itens: a folha põe as armas da classe; [] = nada equipado)
  def visual_de(data)
    custom = data['custom']
    custom = nil unless custom.is_a?(Hash) && custom.to_json.bytesize <= BYTES_DA_CUSTOMIZACAO
    { custom: custom, classe: texto(data['classe']), subclasse: texto(data['subclasse']), equipamento: equipamento_de(data['equipamento']) }
  end

  def equipamento_de(itens)
    return nil unless itens.is_a?(Array)

    itens.first(ITENS_DO_VISUAL).filter_map do |item|
      next unless item.is_a?(Hash)

      limpo = item.to_h.transform_keys(&:to_s).slice(*CAMPOS_DO_ITEM)
      limpo if limpo.to_json.bytesize <= BYTES_DO_ITEM
    end
  end

  def texto(valor) = valor.is_a?(String) && valor.present? ? valor[0, 64] : nil

  def envelope(evento, payload)
    { event: evento, payload: payload, actor_id: @current_user.id, ts: (Time.current.to_f * 1000).round }
  end

  # o mundo do servidor em px (a casca: `Servidores::Casca`, 1000 × 1000 células de 32 px)
  def largura = Servidores::Casca::COLUNAS * 32
  def altura = Servidores::Casca::LINHAS * 32

  def numero(valor, maximo)
    return nil unless valor.is_a?(Numeric) && valor.to_f.finite?

    valor.to_f.round(1).clamp(0.0, maximo.to_f)
  end

  def perfil_de(servidor, user)
    sobrevivente = servidor.vila&.sobreviventes&.find_by(user_id: user.id)
    {
      user_id: user.id,
      nome: sobrevivente&.nome.presence || user.username,
      aparencia: sobrevivente&.aparencia.presence,
      raca: sobrevivente&.raca,
    }
  end

  def authenticate_token(token)
    return nil if token.blank?
    return nil if ValidateJwtToken.where(token: token).exists?

    payload = JsonWebToken.decode(token)
    User.find_by(id: payload[:user_id] || payload[:id])
  rescue ExceptionHandler::InvalidToken, JWT::DecodeError, StandardError
    nil
  end
end
