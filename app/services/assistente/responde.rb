# frozen_string_literal: true

module Assistente
  # O ZARAGOD, o assistente do site (A0 03/12/2026: as regras; A1 03/12: a persona, o histórico e o contexto).
  # Responde pelo Claude como ZARAMIR, o "ZaraGod" (`Assistente::Persona`): guia pelo site, fala dos personagens e das
  # anotações do usuário (`Assistente::ContextoDoUsuario`) e tira dúvidas de regra com as REGRAS DA CASA da mesa (os
  # artigos da seção `regras-da-casa` da wiki, lidos do banco a cada chamada: o que a mesa edita vale na hora).
  #
  # - A chave vem SÓ do servidor (`ANTHROPIC_API_KEY`); nunca vai ao front.
  # - O modelo: `ASSISTENTE_MODELO` (padrão `claude-sonnet-5-5`; `claude-haiku-5-5` é a opção barata).
  # - O limite: `ASSISTENTE_LIMITE_DIARIO` mensagens por usuário por dia (padrão 30), contado só no tipo 'chat'.
  # - A personalidade vem do banco (`AssistenteConfiguracao`, o admin edita em /dm/zaragod); os limites, do código.
  # - O histórico vem do front (o servidor não guarda a conversa): as últimas `HISTORICO` mensagens.
  # - Cada chamada deixa um `AssistenteUso` com os tokens (as mensagens não são guardadas).
  #
  #   Assistente::Responde.call(user:, mensagens: [{ role: 'user', content: '...' }, ...], pagina: '/home')
  #   Assistente::Responde.call(user:, pergunta: '...') # uma pergunta solta (o contrato da A0)
  #   # => { texto:, modelo:, uso: { input_tokens:, output_tokens:, cache_read_tokens:, cache_creation_tokens: },
  #   #      restantes_hoje:, assinatura:, acoes: [{ tipo: 'agenda', resumo:, proposta: }] }
  #
  # CONTRA PROMPT INJECTION (03/12/2026): o histórico vem do front, então
  # - cada fala do ZaraGod sai ASSINADA (HMAC do usuário + texto, `assinatura`); na volta, fala sem assinatura válida
  #   é descartada: ninguém põe palavras na boca dele pela API;
  # - toda mensagem tem teto (`PERGUNTA_MAXIMA` / `RESPOSTA_MAXIMA`) e o histórico inteiro também (`HISTORICO_MAXIMO`);
  # - o que muda a agenda só PROPÕE (`acoes`): grava o clique no "Confirmar" (`AgendaDoUsuario#confirma`).
  #
  # Erros (o controller traduz): `Indisponivel` (sem chave ou a API falhou), `LimiteAtingido`, `PerguntaInvalida`,
  # `Recusada` (o modelo recusou responder).
  class Responde
    MODELO_PADRAO = 'claude-sonnet-5-5'
    LIMITE_PADRAO = 30
    MAX_TOKENS = 4_000
    # Se mesmo a rodada extra vier sem texto: a fala que vai à conversa (a resposta nunca grava vazia).
    RESPOSTA_VAZIA = 'Os ventos do éter engoliram minha resposta, aventureiro. Pergunte de novo.'
    # Com anexo (um PDF para virar páginas da wiki, por exemplo) a resposta é longa: as propostas levam o texto todo.
    MAX_TOKENS_COM_ANEXO = 16_000
    PERGUNTA_MAXIMA = 2_000
    RESPOSTA_MAXIMA = 8_000
    HISTORICO = 12
    HISTORICO_MAXIMO = 30_000
    RODADAS_DE_LEITURA = 4

    # O CRIADOR pelo chat da sessão (04/12/2026): só para o mestre dentro de uma sessão.
    FERRAMENTA_DO_CRIADOR = {
      name: 'abre_o_criador',
      description: 'Só o MESTRE, dentro da sessão: abre o criador da sessão com um pedido de NPC aliado ou de ' \
                   'monstro (o criador monta a ficha nas regras do site, mostra a prévia e só cria no clique). Use ' \
                   'quando o mestre pedir para criar um NPC, aliado, inimigo ou monstro. Não faça perguntas antes: ' \
                   'escreva o pedido completo com o que ele disse e o que a sessão mostra (o nível e as classes do ' \
                   'grupo para o ND, o lugar, o tom); o que faltar, o criador escolhe.',
      input_schema: {
        type: 'object',
        properties: {
          tipo: { type: 'string', enum: %w[aliado monstro] },
          pedido: { type: 'string', description: 'O pedido ao criador, em português, com os detalhes.' }
        },
        required: %w[tipo pedido]
      }
    }.freeze

    REGRA_DO_CRIADOR = <<~TEXTO
      ### Criar NPCs e monstros nesta sessão
      Quando o mestre pedir um NPC, aliado, inimigo ou monstro, chame `abre_o_criador` na hora com um pedido completo
      (o grupo acima dá o nível para o ND e o tom); não pergunte detalhes antes. Diga em uma frase que o criador vai
      abrir com a prévia e que nada é criado até ele clicar em "Criar".
    TEXTO
    SECAO_DAS_REGRAS = 'regras-da-casa'

    class Erro < StandardError; end
    class Indisponivel < Erro; end
    class LimiteAtingido < Erro; end
    class PerguntaInvalida < Erro; end
    class Recusada < Erro; end

    def self.call(**kwargs)
      new(**kwargs).call
    end

    def initialize(user:, pergunta: nil, mensagens: nil, pagina: nil, anexos: nil, client: nil)
      @user = user
      @anexos = anexos
      @mensagens = normaliza(mensagens.presence || [{ role: 'user', content: pergunta }])
      @pergunta = @mensagens.last&.dig(:content).to_s
      @pagina = pagina.to_s.strip.first(200).presence
      @sessao_id = ContextoDaSessao.sessao_da_pagina(@pagina)
      @client = client
    end

    def call
      raise PerguntaInvalida, 'Escreva a pergunta.' if @pergunta.empty?
      raise PerguntaInvalida, "A pergunta passa de #{PERGUNTA_MAXIMA} caracteres." if @pergunta.length > PERGUNTA_MAXIMA

      lidos = Anexos.new(@anexos)
      @blocos_dos_anexos = lidos.blocos
      @imagens_dos_anexos = lidos.imagens
      usadas = AssistenteUso.where(user: @user).do_tipo(tipo).de_hoje.count
      raise LimiteAtingido, "Você já fez os #{limite} pedidos de hoje. Volte amanhã." if usadas >= limite

      mensagem, textos = conversa_com_leituras
      uso = grava_uso(mensagem)

      if mensagem.stop_reason == :refusal
        raise Recusada, 'O ZaraGod não pode responder isso. Tente reformular.'
      end

      texto = textos.map(&:strip).reject(&:empty?).last.to_s
      texto = RESPOSTA_VAZIA if texto.empty?
      {
        texto: texto,
        assinatura: self.class.assina(@user, texto),
        acoes: @acoes || [],
        modelo: uso.modelo,
        uso: uso.slice(:input_tokens, :output_tokens, :cache_read_tokens, :cache_creation_tokens).symbolize_keys,
        restantes_hoje: [limite - usadas - 1, 0].max
      }
    end

    # A assinatura de uma fala do ZaraGod para este usuário (a chave sai do `secret_key_base`; nunca vai ao front).
    def self.assina(user, texto)
      chave = Rails.application.key_generator.generate_key('zaragod-falas', 32)
      OpenSSL::HMAC.hexdigest('SHA256', chave, "#{user.id}:#{texto.to_s.strip}")
    end

    def self.assinatura_valida?(user, texto, assinatura)
      return false if assinatura.blank?

      ActiveSupport::SecurityUtils.secure_compare(assina(user, texto), assinatura.to_s)
    end

    def self.regras_da_casa
      WikiArticle.where(section: SECAO_DAS_REGRAS).order(:position, :id).map do |artigo|
        dados = WikiArticle.sem_segredos(artigo.data)
        corpo = [dados['summary'], dados['description']].map { |t| t.to_s.strip }.reject(&:empty?).uniq.join("\n")
        "### #{dados['title'].presence || artigo.slug}\n#{corpo}"
      end
    end

    private

    # Os GANCHOS que o `RedigeWiki` (a ajuda na wiki) troca: o tipo do uso, o limite do dia, o tamanho e o esforço.
    def tipo
      'chat'
    end

    def limite
      @limite ||= (ENV['ASSISTENTE_LIMITE_DIARIO'].presence || LIMITE_PADRAO).to_i
    end

    def max_tokens
      @blocos_dos_anexos.present? ? MAX_TOKENS_COM_ANEXO : MAX_TOKENS
    end

    # Com anexo, ler o arquivo inteiro pede mais que o esforço baixo.
    def esforco
      @blocos_dos_anexos.present? ? :medium : :low
    end

    # O chat recebe o histórico do front: só aceita as falas do ZaraGod assinadas. A wiki e a sessão montam o seu.
    def exige_assinatura?
      self.class == Responde
    end

    # As LEITURAS que o Claude pode chamar (`DadosDoUsuario`, pelas permissões do usuário); vazio = uma chamada só.
    def ferramentas
      return DadosDoUsuario::TODAS_AS_FERRAMENTAS unless criador_na_sessao?

      DadosDoUsuario::TODAS_AS_FERRAMENTAS + [FERRAMENTA_DO_CRIADOR]
    end

    # O mestre (DM/Admin) de dentro de uma sessão que ele vê: o chat pode abrir o CRIADOR (04/12/2026).
    def criador_na_sessao?
      return @criador_na_sessao unless @criador_na_sessao.nil?

      @criador_na_sessao = @sessao_id.present? && Group.user_is_dm?(@user) && contexto_da_sessao.present?
    end

    def contexto_da_sessao
      return @contexto_da_sessao if defined?(@contexto_da_sessao)

      @contexto_da_sessao = @sessao_id && ContextoDaSessao.call(@user, @sessao_id)
    end

    def modelo
      ENV['ASSISTENTE_MODELO'].presence || MODELO_PADRAO
    end

    def client
      return @client if @client
      raise Indisponivel, 'O ZaraGod está desligado no servidor.' if ENV['ANTHROPIC_API_KEY'].blank?

      @client = Anthropic::Client.new(api_key: ENV['ANTHROPIC_API_KEY'])
    end

    # Pergunta ao Claude e roda as leituras que ele pedir (até `RODADAS_DE_LEITURA`); os tokens de todas as rodadas
    # somam num uso só. Devolve a última mensagem e os textos de cada rodada.
    def conversa_com_leituras
      conversa = mensagens_para_o_claude.dup
      @soma = Hash.new(0)
      textos = []
      mensagem = nil
      RODADAS_DE_LEITURA.times do |rodada|
        mensagem = pergunta_ao_claude(conversa, ultima: rodada == RODADAS_DE_LEITURA - 1)
        soma_uso!(mensagem)
        textos << texto_de(mensagem)
        chamadas = mensagem.content.select { |b| b.type == :tool_use }
        break if chamadas.empty? || mensagem.stop_reason == :refusal

        conversa << { role: 'assistant', content: blocos_de(mensagem) }
        conversa << { role: 'user', content: chamadas.map { |c| executa_leitura(c) } }
      end
      textos << pede_o_texto(conversa, mensagem) if textos.all? { |t| t.to_s.strip.empty? } && mensagem.stop_reason != :refusal
      [mensagem, textos]
    end

    # Todas as rodadas sem texto (só leituras, ou o pensamento comeu os tokens): uma rodada a mais, sem ferramentas,
    # pedindo a resposta em texto. O pedido vai SEMPRE (04/12/2026): reenviar a mesma conversa (terminada no
    # `tool_result`) devolvia o mesmo vazio. Se a rodada parou no teto, a extra tem o dobro. Os tokens somam no uso.
    PEDIDO_DO_TEXTO = 'Responda agora, em texto, com o que você já leu.'

    def pede_o_texto(conversa, mensagem)
      Rails.logger.warn("[assistente] resposta sem texto: stop_reason=#{mensagem.stop_reason} "                         "output_tokens=#{mensagem.usage&.output_tokens.to_i}")
      blocos = blocos_de(mensagem)
      conversa << { role: 'assistant', content: blocos } if blocos.any? && blocos.none? { |b| b[:type] == 'tool_use' }
      if conversa.last[:role] == 'user'
        ultima = conversa.pop
        conteudo = ultima[:content].is_a?(Array) ? ultima[:content] : [{ type: 'text', text: ultima[:content].to_s }]
        conversa << ultima.merge(content: conteudo + [{ type: 'text', text: PEDIDO_DO_TEXTO }])
      else
        conversa << { role: 'user', content: PEDIDO_DO_TEXTO }
      end
      teto = mensagem.stop_reason == :max_tokens ? max_tokens * 2 : max_tokens
      extra = pergunta_ao_claude(conversa, ultima: true, teto: teto)
      soma_uso!(extra)
      texto_de(extra)
    end

    # Na última rodada as ferramentas continuam declaradas (a conversa já tem chamadas), mas com `tool_choice: none`:
    # o Claude responde com o que já leu.
    def pergunta_ao_claude(conversa, ultima: false, teto: max_tokens)
      pedido = {
        model: modelo.to_sym,
        max_tokens: teto,
        output_config: { effort: esforco },
        system_: prompt_do_sistema,
        messages: conversa
      }
      if ferramentas.any?
        pedido[:tools] = ferramentas
        pedido[:tool_choice] = { type: :none } if ultima
      end
      client.messages.create(**pedido)
    rescue Anthropic::Errors::APIError => e
      Rails.logger.warn("[assistente] a API falhou: #{e.class} #{e.message.to_s.first(200)}")
      raise Indisponivel, 'O ZaraGod está ocupado agora. Tente de novo em instantes.'
    end

    # Dois blocos, cada um com o seu ponto de cache: o 1º (persona + mapa + regras da casa) é o mesmo para todos; o
    # 2º (o contexto do usuário) é o mesmo nas mensagens seguidas da conversa dele.
    def prompt_do_sistema
      regras = self.class.regras_da_casa
      fixo = "#{persona}\n#{Persona::REGRAS_DO_CHAT}\n#{Persona::MAPA_DO_SITE}"
      fixo += "\n## REGRAS DA CASA desta mesa\n\n#{regras.join("\n\n")}\n" if regras.any?
      [
        { type: 'text', text: fixo, cache_control: { type: 'ephemeral' } },
        { type: 'text', text: ContextoDoUsuario.call(@user), cache_control: { type: 'ephemeral' } }
      ] + bloco_da_sessao
    end

    # O 3º bloco (04/12/2026): a sessão onde o usuário está, com o seu ponto de cache (muda só com a mesa).
    def bloco_da_sessao
      return [] if contexto_da_sessao.blank?

      texto = contexto_da_sessao
      texto += "\n#{REGRA_DO_CRIADOR}" if criador_na_sessao?
      [{ type: 'text', text: texto, cache_control: { type: 'ephemeral' } }]
    end

    # A personalidade que o admin escreveu (ou a padrão) + o papel e os limites fixos.
    def persona
      Persona.texto(AssistenteConfiguracao.personalidade_efetiva)
    end

    # O histórico que o front manda: só `user`/`assistant`, texto, as últimas `HISTORICO`, começando por `user` e
    # terminando no `user` (a pergunta nova). Mensagens seguidas do mesmo papel viram uma. No chat, a fala do
    # assistente sem assinatura válida cai (conferida antes de cortar); as antigas do usuário são cortadas no teto e o
    # histórico inteiro cabe em `HISTORICO_MAXIMO` (a pergunta nova, inteira, para o `call` recusar se passar).
    def normaliza(mensagens)
      lista = Array(mensagens).filter_map do |m|
        m = m.to_unsafe_h if m.respond_to?(:to_unsafe_h)
        m = m.to_h.symbolize_keys
        papel = m[:role].to_s
        texto = m[:content].to_s.strip
        next if texto.empty? || !%w[user assistant].include?(papel)
        next if papel == 'assistant' && exige_assinatura? &&
                !self.class.assinatura_valida?(@user, texto, m[:assinatura])

        { role: papel, content: texto }
      end
      ultima = lista.rindex { |m| m[:role] == 'user' }
      lista = lista.each_with_index.map do |m, i|
        teto = m[:role] == 'assistant' ? RESPOSTA_MAXIMA : PERGUNTA_MAXIMA
        i == ultima ? m : m.merge(content: m[:content].first(teto))
      end
      lista = lista.chunk_while { |a, b| a[:role] == b[:role] }
                   .map { |grupo| { role: grupo.first[:role], content: grupo.map { |m| m[:content] }.join("\n\n") } }
      lista = lista.last(HISTORICO)
      lista.shift while lista.first && lista.first[:role] != 'user'
      lista.pop while lista.last && lista.last[:role] != 'user'
      lista.shift(2) while lista.size > 1 && lista.sum { |m| m[:content].length } > HISTORICO_MAXIMO
      lista.shift while lista.first && lista.first[:role] != 'user'
      lista
    end

    # A página onde o usuário está vai na pergunta nova (não no sistema, para não quebrar o cache); os anexos
    # (imagens, PDFs, planilhas: `Anexos`) também, antes do texto.
    def mensagens_para_o_claude
      return @mensagens unless @pagina || @blocos_dos_anexos.present?

      *antes, ultima = @mensagens
      texto = @pagina ? "[O usuário está na página #{@pagina}]\n\n#{ultima[:content]}" : ultima[:content]
      conteudo = @blocos_dos_anexos.present? ? [*@blocos_dos_anexos, { type: 'text', text: texto }] : texto
      antes + [{ role: 'user', content: conteudo }]
    end

    def executa_leitura(chamada)
      entrada = (chamada.input || {}).to_h.deep_stringify_keys
      dado = if chamada.name.to_s == FERRAMENTA_DO_CRIADOR[:name]
               propoe_o_criador(entrada)
             else
               DadosDoUsuario.new(@user, imagens: @imagens_dos_anexos).executa(chamada.name, entrada)
             end
      if dado.is_a?(Hash) && dado[:proposta]
        (@acoes ||= []) << { tipo: dado[:tipo] || 'agenda', resumo: dado[:resumo], proposta: dado[:proposta] }
      end
      { type: 'tool_result', tool_use_id: chamada.id, content: dado.to_json }
    rescue DadosDoUsuario::NaoEncontrado, ArgumentError => e
      { type: 'tool_result', tool_use_id: chamada.id, is_error: true, content: e.message }
    end

    # O chat não cria: devolve a ação `criacao` e o front abre o criador da sessão com o pedido (que mostra a prévia
    # e só grava no "Criar", pelo `ConfirmaCriacao`). Fora da sessão do mestre a ferramenta nem é oferecida.
    def propoe_o_criador(entrada)
      raise DadosDoUsuario::NaoEncontrado, 'Só o mestre, dentro da sessão, cria NPCs e monstros.' unless criador_na_sessao?

      pedido = entrada['pedido'].to_s.strip.first(PERGUNTA_MAXIMA)
      raise DadosDoUsuario::NaoEncontrado, 'Escreva o pedido da criação.' if pedido.empty?

      tipo = %w[aliado monstro].include?(entrada['tipo']) ? entrada['tipo'] : nil
      rotulo = { 'aliado' => 'um NPC aliado', 'monstro' => 'um monstro' }.fetch(tipo, 'a criação')
      { tipo: 'criacao', resumo: "Abrir o criador da sessão para #{rotulo}: #{pedido.first(160)}",
        proposta: { schedule_id: @sessao_id, tipo: tipo, pedido: pedido }.compact }
    end

    # A resposta do Claude de volta na conversa (texto e chamadas), como hashes simples.
    def blocos_de(mensagem)
      mensagem.content.filter_map do |b|
        case b.type
        when :text then { type: 'text', text: b.text } if b.text.to_s.strip.present?
        when :tool_use then { type: 'tool_use', id: b.id, name: b.name.to_s, input: (b.input || {}).to_h }
        end
      end
    end

    def soma_uso!(mensagem)
      u = mensagem.usage
      @soma[:input_tokens] += u&.input_tokens.to_i
      @soma[:output_tokens] += u&.output_tokens.to_i
      @soma[:cache_read_tokens] += u&.cache_read_input_tokens.to_i
      @soma[:cache_creation_tokens] += u&.cache_creation_input_tokens.to_i
    end

    def texto_de(mensagem)
      mensagem.content.select { |bloco| bloco.type == :text }.map(&:text).join("\n").strip
    end

    def grava_uso(mensagem)
      AssistenteUso.create!(
        user: @user,
        tipo: tipo,
        modelo: mensagem.model.to_s.presence || modelo,
        input_tokens: @soma[:input_tokens],
        output_tokens: @soma[:output_tokens],
        cache_read_tokens: @soma[:cache_read_tokens],
        cache_creation_tokens: @soma[:cache_creation_tokens],
        stop_reason: mensagem.stop_reason.to_s,
        tamanho_da_pergunta: @pergunta.length
      )
    end
  end
end
