# frozen_string_literal: true

module Assistente
  # O ZARAGOD NA WIKI (03/12/2026): ajuda o mestre (DM, Admin ou Editor) a escrever um artigo da wiki no editor:
  # formatar, melhorar a escrita, organizar em seções, pôr as imagens que o mestre pedir (pela URL que ele der).
  #
  # - O artigo atual vai na mensagem nova como DADO (entre tags); o histórico curto da conversa vem do front.
  # - A resposta: um comentário curto na voz do ZaraGod e, quando houver mudança, o artigo INTEIRO revisado entre
  #   `<artigo>` e `</artigo>`. Nada é gravado aqui: o front mostra a proposta e o mestre decide aplicar.
  # - O limite é à parte do chat: `ASSISTENTE_LIMITE_WIKI` pedidos por dia (padrão 60), o uso com `tipo: 'wiki'`.
  #
  #   Assistente::RedigeWiki.call(user:, mensagens: [{ role: 'user', content: 'melhora a escrita' }],
  #                               conteudo: "# Título\n...", secao: 'reinos', titulo: 'Reinos')
  #   # => { comentario:, artigo: String | nil, texto:, modelo:, uso:, restantes_hoje:, incompleto: }
  class RedigeWiki < Responde
    LIMITE_WIKI_PADRAO = 60
    MAX_TOKENS_WIKI = 16_000
    CONTEUDO_MAXIMO = 64_000
    ARTIGO = %r{<artigo>\s*(.*?)\s*</artigo>}m

    REGRAS_DA_WIKI = <<~TEXTO
      ## NA WIKI: VOCÊ AJUDA O MESTRE A ESCREVER UM ARTIGO

      O mestre está no editor de um artigo da wiki do mundo da mesa (o lore). Ele manda o artigo atual (entre as tags
      <artigo_atual>) e um pedido: formatar, melhorar a escrita, organizar, revisar, resumir, criar uma seção, pôr uma
      imagem, escrever um rascunho a partir das ideias dele...

      Como responder:
      1. Primeiro um COMENTÁRIO curto (1 a 3 frases) na sua voz, dizendo o que você mudou ou respondendo a pergunta.
      2. Se o pedido muda o artigo, depois do comentário venha o ARTIGO INTEIRO revisado, entre <artigo> e </artigo>,
         pronto para substituir o atual. Nunca mande só um pedaço. Se o pedido é só uma pergunta ou uma opinião, não
         mande o <artigo>.

      O texto DO ARTIGO (dentro de <artigo>):
      - É lore: escrito no tom do mundo da mesa, claro e bem escrito, em português do Brasil, SEM a sua zoeira e SEM
        palavrão (a sua personalidade fica só no comentário).
      - Markdown: a 1ª linha é `# Título` (o título do artigo); `##` e `###` para as seções; parágrafos curtos;
        listas com `- `; **negrito** para nomes importantes; tabelas Markdown quando houver dados em colunas; `> ` para
        citações e lendas.
      - Imagens: `![descrição curta](URL)`, SÓ com a URL que o mestre der no pedido (http ou https). Nunca invente uma
        URL nem tire imagem de outro lugar. Ponha a imagem onde ele pedir; sem indicação, perto do trecho que ela
        ilustra. Mantenha as imagens que já estão no artigo, a não ser que ele peça para tirar.
      - Preserve os fatos do artigo: melhore a forma, não mude o lore. Só crie conteúdo novo (nomes, lugares,
        história) quando o mestre pedir; aí marque no comentário o que você inventou, para ele conferir.
      - Não ponha HTML nem scripts; só Markdown.
    TEXTO

    def initialize(user:, mensagens: nil, conteudo: nil, secao: nil, titulo: nil, client: nil)
      super(user: user, mensagens: mensagens, client: client)
      @conteudo = conteudo.to_s.gsub("\r\n", "\n")
      @secao = secao.to_s.strip.first(80).presence
      @titulo = titulo.to_s.strip.first(120).presence
    end

    def call
      raise PerguntaInvalida, "O artigo passa de #{CONTEUDO_MAXIMO} caracteres." if @conteudo.length > CONTEUDO_MAXIMO

      resultado = super
      artigo = resultado[:texto][ARTIGO, 1]
      incompleto = artigo.nil? && resultado[:texto].include?('<artigo>')
      comentario = resultado[:texto].sub(ARTIGO, '').sub(/<artigo>.*\z/m, '').strip
      comentario = 'Pronto, aprendiz. Confere a proposta.' if comentario.empty? && artigo
      if incompleto
        comentario = "#{comentario}\n\n(O artigo ficou grande demais e veio cortado: peça uma parte de cada vez.)".strip
      end

      resultado.merge(comentario: comentario, artigo: artigo.presence, incompleto: incompleto)
    end

    private

    def tipo
      'wiki'
    end

    def limite
      @limite ||= (ENV['ASSISTENTE_LIMITE_WIKI'].presence || LIMITE_WIKI_PADRAO).to_i
    end

    def max_tokens
      MAX_TOKENS_WIKI
    end

    def esforco
      :medium
    end

    # A wiki não lê os dados do usuário: uma chamada só.
    def ferramentas
      []
    end

    # Um bloco só (a persona + as regras da wiki): o mesmo para todos os pedidos, fica em cache.
    def prompt_do_sistema
      [{ type: 'text', text: "#{persona}\n#{REGRAS_DA_WIKI}", cache_control: { type: 'ephemeral' } }]
    end

    # O artigo atual vai junto do pedido novo, como dado.
    def mensagens_para_o_claude
      *antes, ultima = @mensagens
      onde = [@secao && "seção \"#{@secao}\"", @titulo && "editor \"#{@titulo}\""].compact.join(', ')
      atual = @conteudo.strip.empty? ? '(o artigo está vazio)' : @conteudo
      antes + [{
        role: 'user',
        content: "<artigo_atual#{onde.empty? ? '' : " (#{onde})"}>\n#{atual}\n</artigo_atual>\n\nO pedido do mestre:\n" \
                 "#{ultima[:content]}"
      }]
    end
  end
end
