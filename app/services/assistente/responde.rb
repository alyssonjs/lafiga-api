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
  #   #      restantes_hoje: }
  #
  # Erros (o controller traduz): `Indisponivel` (sem chave ou a API falhou), `LimiteAtingido`, `PerguntaInvalida`,
  # `Recusada` (o modelo recusou responder).
  class Responde
    MODELO_PADRAO = 'claude-sonnet-5-5'
    LIMITE_PADRAO = 30
    MAX_TOKENS = 4_000
    PERGUNTA_MAXIMA = 2_000
    RESPOSTA_MAXIMA = 8_000
    HISTORICO = 12
    SECAO_DAS_REGRAS = 'regras-da-casa'

    class Erro < StandardError; end
    class Indisponivel < Erro; end
    class LimiteAtingido < Erro; end
    class PerguntaInvalida < Erro; end
    class Recusada < Erro; end

    def self.call(**kwargs)
      new(**kwargs).call
    end

    def initialize(user:, pergunta: nil, mensagens: nil, pagina: nil, client: nil)
      @user = user
      @mensagens = normaliza(mensagens.presence || [{ role: 'user', content: pergunta }])
      @pergunta = @mensagens.last&.dig(:content).to_s
      @pagina = pagina.to_s.strip.first(200).presence
      @client = client
    end

    def call
      raise PerguntaInvalida, 'Escreva a pergunta.' if @pergunta.empty?
      raise PerguntaInvalida, "A pergunta passa de #{PERGUNTA_MAXIMA} caracteres." if @pergunta.length > PERGUNTA_MAXIMA

      usadas = AssistenteUso.where(user: @user).do_tipo(tipo).de_hoje.count
      raise LimiteAtingido, "Você já fez os #{limite} pedidos de hoje. Volte amanhã." if usadas >= limite

      mensagem = pergunta_ao_claude
      uso = grava_uso(mensagem)

      if mensagem.stop_reason == :refusal
        raise Recusada, 'O ZaraGod não pode responder isso. Tente reformular.'
      end

      {
        texto: texto_de(mensagem),
        modelo: uso.modelo,
        uso: uso.slice(:input_tokens, :output_tokens, :cache_read_tokens, :cache_creation_tokens).symbolize_keys,
        restantes_hoje: [limite - usadas - 1, 0].max
      }
    end

    def self.regras_da_casa
      WikiArticle.where(section: SECAO_DAS_REGRAS).order(:position, :id).map do |artigo|
        dados = artigo.data || {}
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
      MAX_TOKENS
    end

    def esforco
      :low
    end

    def modelo
      ENV['ASSISTENTE_MODELO'].presence || MODELO_PADRAO
    end

    def client
      return @client if @client
      raise Indisponivel, 'O ZaraGod está desligado no servidor.' if ENV['ANTHROPIC_API_KEY'].blank?

      @client = Anthropic::Client.new(api_key: ENV['ANTHROPIC_API_KEY'])
    end

    def pergunta_ao_claude
      client.messages.create(
        model: modelo.to_sym,
        max_tokens: max_tokens,
        output_config: { effort: esforco },
        system_: prompt_do_sistema,
        messages: mensagens_para_o_claude
      )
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
      ]
    end

    # A personalidade que o admin escreveu (ou a padrão) + o papel e os limites fixos.
    def persona
      Persona.texto(AssistenteConfiguracao.personalidade_efetiva)
    end

    # O histórico que o front manda: só `user`/`assistant`, texto, as últimas `HISTORICO`, começando por `user` e
    # terminando no `user` (a pergunta nova). Mensagens seguidas do mesmo papel viram uma.
    def normaliza(mensagens)
      lista = Array(mensagens).filter_map do |m|
        m = m.to_unsafe_h if m.respond_to?(:to_unsafe_h)
        m = m.to_h.symbolize_keys
        papel = m[:role].to_s
        texto = m[:content].to_s.strip
        next if texto.empty? || !%w[user assistant].include?(papel)

        { role: papel, content: papel == 'assistant' ? texto.first(RESPOSTA_MAXIMA) : texto }
      end
      lista = lista.chunk_while { |a, b| a[:role] == b[:role] }
                   .map { |grupo| { role: grupo.first[:role], content: grupo.map { |m| m[:content] }.join("\n\n") } }
      lista = lista.last(HISTORICO)
      lista.shift while lista.first && lista.first[:role] != 'user'
      lista.pop while lista.last && lista.last[:role] != 'user'
      lista
    end

    # A página onde o usuário está vai na pergunta nova (não no sistema, para não quebrar o cache).
    def mensagens_para_o_claude
      return @mensagens unless @pagina

      *antes, ultima = @mensagens
      antes + [{ role: 'user', content: "[O usuário está na página #{@pagina}]\n\n#{ultima[:content]}" }]
    end

    def texto_de(mensagem)
      mensagem.content.select { |bloco| bloco.type == :text }.map(&:text).join("\n").strip
    end

    def grava_uso(mensagem)
      uso = mensagem.usage
      AssistenteUso.create!(
        user: @user,
        tipo: tipo,
        modelo: mensagem.model.to_s.presence || modelo,
        input_tokens: uso&.input_tokens.to_i,
        output_tokens: uso&.output_tokens.to_i,
        cache_read_tokens: uso&.cache_read_input_tokens.to_i,
        cache_creation_tokens: uso&.cache_creation_input_tokens.to_i,
        stop_reason: mensagem.stop_reason.to_s,
        tamanho_da_pergunta: @pergunta.length
      )
    end
  end
end
