# frozen_string_literal: true

module Assistente
  # O ZARAGOD CRIADOR (C1 03/12/2026; doc `docs/assistente/zaragod-criador-E0.md`, D1–D4 = A): dentro da sessão o
  # mestre pede um ALIADO (um personagem pelas regras da criação, dono o mestre, `isNPC`, ligado à sessão) ou um
  # MONSTRO (homebrew livre + o NPC do combate), com itens mágicos novos quando faltarem no catálogo.
  #
  # O Claude usa FERRAMENTAS: busca e lê o catálogo do site (`CatalogoDaCriacao`) e entrega a proposta em
  # `propoe_criacao`. A proposta passa pelo `ValidaProposta`; com erro, volta ao Claude como `tool_result` de erro
  # para ele corrigir (até `RODADAS` rodadas). Sem proposta (só texto), é uma PERGUNTA ao mestre (D4: nome ambíguo).
  # Nada é gravado aqui: o front mostra a prévia e o mestre confirma (`ConfirmaCriacao`).
  #
  #   Assistente::CriaNaSessao.call(user:, mensagens: [{ role: 'user', content: 'um goblin ND 1 com...' }])
  #   # => { texto:, proposta: Hash | nil, previa: Hash | nil, avisos: [], modelo:, uso:, restantes_hoje: }
  class CriaNaSessao < Responde
    LIMITE_CRIACAO_PADRAO = 20
    MAX_TOKENS_CRIACAO = 8_000
    RODADAS = 8

    REGRAS_DA_CRIACAO = <<~TEXTO
      ## NA SESSÃO: VOCÊ CRIA ALIADOS E MONSTROS PARA O MESTRE

      O mestre está numa sessão de jogo e pede para você criar:
      - um ALIADO do grupo (um NPC que é um personagem de verdade: raça, classe, nível, talentos, magias, itens), ou
      - um MONSTRO (livre: atributos, traços e ações como o mestre quiser).
      Ele pode dar tudo detalhado ("anão bárbaro nível 5 do Caminho do Furioso com o talento Sentinela") ou quase nada
      ("um aliado aleatório nível 3"). O que ele não disser, VOCÊ escolhe, com bom senso e coerência.

      Como trabalhar:
      1. Use `busca_no_catalogo` e `detalhe_do_catalogo` para achar os registros DO SITE (raça, sub-raça, classe,
         subclasse, talento, magia, item mágico, antecedente). Use os ids que o catálogo devolver; nunca invente um id.
      2. Leia o detalhe da CLASSE antes de propor um aliado: perícias (quantas e quais), nível da subclasse, níveis de
         ASI e as magias por nível.
      3. Entregue com `propoe_criacao`. Se voltar erro, corrija e chame de novo.
      4. Se o pedido for ambíguo (um nome que bate com mais de um registro, uma subclasse que não existe no site),
         NÃO chame `propoe_criacao`: pergunte ao mestre em texto, curto, com as opções.

      Regras do ALIADO (as mesmas da criação de personagem do site):
      - atributos_base SEM o bônus racial, pelo arranjo padrão (15,14,13,12,10,8) em `metodo_atributos: "padrao"`,
        ou pela compra de pontos (8..15, até 27 pontos) em "compra". O bônus racial o site aplica.
      - Raças com bônus à escolha: `atributos_raciais_escolhidos` (ex.: ["DEX","CHA"]).
      - Perícias: exatamente as da lista da classe, na quantidade dela, com os nomes do catálogo.
      - Subclasse só a partir do nível dela (e obrigatória dali em diante).
      - Um ASI por nível de ASI até o nível do aliado: `{ "nivel": 4, "talento": "<id>" }` ou
        `{ "nivel": 4, "atributos": ["str"] }` (+2) ou `["str","con"]` (+1 cada). Nenhum atributo passa de 20.
      - Magias: só conjuradores; da lista da classe, até o círculo do nível, na quantidade da tabela. Truques em
        `truques`, o resto em `magias`. Escolhas obrigatórias de nível (estilo de luta, invocações) em `escolhas`.
      - Itens: ids (slug) do catálogo de itens mágicos ou nomes de `itens_novos`.

      Regras do MONSTRO: livre (o mestre manda), mas com nome, CA, PV, ND, os 6 atributos (1..30) e ações com
      acerto e dano coerentes com o ND.

      ITENS NOVOS (quando o item pedido não existe no catálogo; busque antes): `itens_novos` com nome, raridade,
      categoria, descrição e `efeitos` que o motor do site conhece, por exemplo:
      `{"kind":"weapon_is_magical","value":true}`, `{"kind":"attack_bonus","value":1}`,
      `{"kind":"damage_bonus_flat","value":2}`, `{"kind":"damage_bonus_dice","dice":"1d6","damage_type":"fogo"}`,
      `{"kind":"resistance","damage_type":"fogo"}`, `{"kind":"ac_bonus","value":1}`.
      Uma mecânica que o motor não roda (ex.: "+3 de sangramento no 2º acerto no mesmo alvo") vai como
      `{"kind":"passive_feature","name":"...","desc":"..."}` e você AVISA o mestre no comentário que ela é descrita,
      não automática.

      No texto que acompanha a proposta: um comentário curto, na sua voz, do que você criou e do que escolheu por
      conta própria. Nada de repetir a ficha inteira (o site mostra a prévia).
    TEXTO

    FERRAMENTAS = [
      {
        name: 'busca_no_catalogo',
        description: 'Busca registros do catálogo do site por nome ou id (até 20). Devolve id e nome.',
        input_schema: {
          type: 'object',
          properties: {
            tipo: { type: 'string', enum: CatalogoDaCriacao::TIPOS },
            termo: { type: 'string', description: 'Parte do nome (PT ou EN) ou do id; vazio lista os primeiros.' }
          },
          required: %w[tipo]
        }
      },
      {
        name: 'detalhe_do_catalogo',
        description: 'As regras de um registro: a classe (perícias, subclasses, ASI, magia por nível), a raça ' \
                     '(sub-raças, bônus), a magia (classes, descrição), o talento, o item mágico (efeitos), o monstro.',
        input_schema: {
          type: 'object',
          properties: {
            tipo: { type: 'string', enum: CatalogoDaCriacao::TIPOS },
            id: { type: 'string', description: 'O id que a busca devolveu.' }
          },
          required: %w[tipo id]
        }
      },
      {
        name: 'propoe_criacao',
        description: 'Entrega a criação para o mestre conferir. Volta erro se algo fugir das regras.',
        input_schema: {
          type: 'object',
          properties: {
            tipo: { type: 'string', enum: %w[aliado monstro] },
            aliado: {
              type: 'object',
              description: 'nome, raca, sub_raca, classe, subclasse, nivel, antecedente, alinhamento (id), ' \
                           'metodo_atributos (padrao|compra), atributos_base {str,dex,con,int,wis,cha}, ' \
                           'atributos_raciais_escolhidos [], pericias [], asi [{nivel, talento | atributos}], ' \
                           'truques [], magias [], escolhas {nivel: {chave: [..]}}, itens [], papel, descricao, ' \
                           'aparencia {genero, pele, olhos, cabelo, cor_do_cabelo, barba, cor_da_barba, ' \
                           'sobrancelhas, expressao, cores_da_roupa {primaria, secundaria, destaque, couro, metal}}'
            },
            monstro: {
              type: 'object',
              description: 'nome, tamanho (tiny|small|medium|large|huge|gargantuan), tipo, alinhamento, nd, ca, ' \
                           'pv, dado_de_vida, deslocamento (m), atributos {str..cha}, pericias {nome: bonus}, ' \
                           'resistencias [], imunidades [], sentidos, idiomas [], tracos [{nome, descricao}], ' \
                           'acoes [{nome, descricao, acerto, dano (ex. 1d6+2), tipo_de_dano, alcance}], itens [], ' \
                           'aparencia {modelo}'
            },
            itens_novos: {
              type: 'array',
              items: {
                type: 'object',
                properties: {
                  nome: { type: 'string' }, raridade: { type: 'string' }, categoria: { type: 'string' },
                  sub_categoria: { type: 'string' }, descricao: { type: 'string' }, sintonizacao: { type: 'boolean' },
                  efeitos: { type: 'array', items: { type: 'object' } }
                },
                required: %w[nome raridade categoria descricao]
              }
            }
          },
          required: %w[tipo]
        }
      }
    ].freeze

    def call
      raise PerguntaInvalida, 'Escreva o pedido.' if @pergunta.empty?
      raise PerguntaInvalida, "O pedido passa de #{PERGUNTA_MAXIMA} caracteres." if @pergunta.length > PERGUNTA_MAXIMA

      usadas = AssistenteUso.where(user: @user).do_tipo(tipo).de_hoje.count
      raise LimiteAtingido, "Você já fez os #{limite} pedidos de criação de hoje. Volte amanhã." if usadas >= limite

      conversa = mensagens_para_o_claude.dup
      @soma = Hash.new(0)
      proposta = nil
      validacao = nil
      textos = []
      mensagem = nil

      RODADAS.times do
        mensagem = pergunta_ao_claude_com(conversa)
        soma_uso!(mensagem)
        break if mensagem.stop_reason == :refusal

        textos << texto_de(mensagem)
        chamadas = mensagem.content.select { |b| b.type == :tool_use }
        break if chamadas.empty?

        conversa << { role: 'assistant', content: blocos_de(mensagem) }
        resultados = chamadas.map do |chamada|
          entrada = (chamada.input || {}).to_h.deep_stringify_keys
          if chamada.name.to_s == 'propoe_criacao'
            validacao = ValidaProposta.call(entrada)
            if validacao[:erros].empty?
              proposta = entrada
              { type: 'tool_result', tool_use_id: chamada.id, content: 'Proposta válida; o mestre vai conferir.' }
            else
              { type: 'tool_result', tool_use_id: chamada.id, is_error: true,
                content: "Corrija e proponha de novo:\n- #{validacao[:erros].join("\n- ")}" }
            end
          else
            executa_leitura(chamada, entrada)
          end
        end
        break if proposta

        conversa << { role: 'user', content: resultados }
      end

      uso = grava_uso_somado(mensagem)
      raise Recusada, 'O ZaraGod não pode criar isso. Tente reformular.' if mensagem&.stop_reason == :refusal

      texto = textos.map(&:strip).reject(&:empty?).last.to_s
      if proposta.nil? && texto.empty?
        texto = validacao ? "Não consegui fechar a criação nas regras:\n- #{validacao[:erros].first(6).join("\n- ")}" :
                            'Não consegui montar a criação. Dê mais detalhes do que você quer.'
      end

      {
        texto: texto,
        proposta: proposta,
        previa: proposta && Previa.de(validacao[:resolvida], proposta['tipo']),
        avisos: proposta ? validacao[:avisos] : [],
        modelo: uso.modelo,
        uso: uso.slice(:input_tokens, :output_tokens, :cache_read_tokens, :cache_creation_tokens).symbolize_keys,
        restantes_hoje: [limite - usadas - 1, 0].max
      }
    end

    private

    def tipo
      'criacao'
    end

    def limite
      @limite ||= (ENV['ASSISTENTE_LIMITE_CRIACAO'].presence || LIMITE_CRIACAO_PADRAO).to_i
    end

    def max_tokens
      MAX_TOKENS_CRIACAO
    end

    def esforco
      :medium
    end

    # Com a sessão (04/12/2026): o grupo da mesa vai junto, para o ND e o nível saírem na medida dos personagens.
    def prompt_do_sistema
      blocos = [{ type: 'text', text: "#{persona}\n#{REGRAS_DA_CRIACAO}\n#{AparenciaLpc.texto_das_opcoes}", cache_control: { type: 'ephemeral' } }]
      return blocos if contexto_da_sessao.blank?

      blocos + [{ type: 'text', text: "#{contexto_da_sessao}\n#{REGRA_DO_GRUPO}", cache_control: { type: 'ephemeral' } }]
    end

    REGRA_DO_GRUPO = <<~TEXTO
      ### A criação nesta sessão
      Meça pelo grupo acima: o monstro com ND que desafie esses personagens (o nível, as classes, os PV); o aliado no
      nível do grupo ou abaixo, sem roubar a cena. Use o lugar e o tom da sessão quando o pedido não disser.
    TEXTO

    def pergunta_ao_claude_com(conversa)
      client.messages.create(
        model: modelo.to_sym,
        max_tokens: max_tokens,
        output_config: { effort: esforco },
        system_: prompt_do_sistema,
        tools: FERRAMENTAS,
        messages: conversa
      )
    rescue Anthropic::Errors::APIError => e
      Rails.logger.warn("[assistente] a API falhou na criação: #{e.class} #{e.message.to_s.first(200)}")
      raise Indisponivel, 'O ZaraGod está ocupado agora. Tente de novo em instantes.'
    end

    def executa_leitura(chamada, entrada)
      dado = case chamada.name.to_s
             when 'busca_no_catalogo' then CatalogoDaCriacao.busca(entrada['tipo'], entrada['termo'])
             when 'detalhe_do_catalogo' then CatalogoDaCriacao.detalhe(entrada['tipo'], entrada['id'])
             else raise ArgumentError, "ferramenta desconhecida: #{chamada.name}"
             end
      { type: 'tool_result', tool_use_id: chamada.id, content: dado.to_json }
    rescue ArgumentError => e
      { type: 'tool_result', tool_use_id: chamada.id, is_error: true, content: e.message }
    end

    def grava_uso_somado(mensagem)
      AssistenteUso.create!(
        user: @user, tipo: tipo, modelo: mensagem&.model.to_s.presence || modelo,
        input_tokens: @soma[:input_tokens], output_tokens: @soma[:output_tokens],
        cache_read_tokens: @soma[:cache_read_tokens], cache_creation_tokens: @soma[:cache_creation_tokens],
        stop_reason: mensagem&.stop_reason.to_s, tamanho_da_pergunta: @pergunta.length
      )
    end

    # A PRÉVIA que o front mostra antes do mestre confirmar (nomes legíveis, não os ids).
    module Previa
      module_function

      def de(r, tipo)
        base = { tipo: tipo, itens_novos: r[:itens_novos].map { |i| i.slice(:nome, :raridade, :categoria, :descricao, :efeitos) } }
        return base.merge(monstro: monstro(r[:monstro])) if tipo == 'monstro'

        a = r[:aliado]
        base.merge(aliado: {
          nome: a[:nome], nivel: a[:nivel], raca: a[:raca]&.name, sub_raca: a[:sub_raca]&.name,
          classe: a[:klass]&.name, subclasse: a[:subklass]&.name, antecedente: a[:antecedente]&.name,
          atributos: a[:atributos_finais], pericias: a[:pericias],
          asi: a[:asi].map { |x| x[:talento] ? "#{x[:nivel]}: #{x[:talento].name}" : "#{x[:nivel]}: +#{x[:atributos].join('/+')}" },
          truques: a[:truques].map(&:name), magias: a[:magias].map(&:name),
          itens: a[:itens].map { |i| i[:nome] || i[:novo] }, papel: a[:papel], descricao: a[:descricao],
          aparencia: a[:aparencia]
        })
      end

      def monstro(m)
        m.slice('nome', 'tamanho', 'tipo', 'nd', 'ca', 'pv', 'atributos', 'tracos', 'acoes')
         .merge('itens' => Array(m['itens']).map { |i| i[:nome] || i[:novo] }, 'modelo' => m['modelo'])
      end
    end
  end
end
