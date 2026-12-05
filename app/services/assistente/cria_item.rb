# frozen_string_literal: true

module Assistente
  # A FORJA DO ZARAGOD (06/12/2026, a mesa): o mestre pede um item que faça coisas específicas e o ZaraGod o monta
  # com o que o site já tem: um item MÁGICO (`MagicItem`, com os efeitos que o motor roda) ou um item COMUM (`Item`
  # do compêndio, a partir de um item base do catálogo). Quando nenhum efeito do motor nem parâmetro da mesa serve,
  # ele CRIA um parâmetro novo (`cria_parametro`), que é gravado na hora em `ParametroDeItem` e fica canônico para as
  # próximas criações. O item em si só é gravado no "Criar" do mestre (`ConfirmaItem`).
  #
  #   Assistente::CriaItem.call(user:, mensagens: [{ role: 'user', content: 'uma adaga que...' }])
  #   # => { texto:, proposta:, previa:, avisos:, parametros_novos: [], modelo:, uso:, restantes_hoje: }
  class CriaItem < CriaNaSessao
    LIMITE_ITEM_PADRAO = 20

    REGRAS_DA_FORJA = <<~TEXTO
      ## A FORJA: VOCÊ CRIA ITENS PARA O MESTRE

      Você é o especialista em itens do site: o mestre pede um item que faça coisas específicas e você o monta com os
      parâmetros que o site já tem. Pode ser um item MÁGICO (`tipo: "magico"`) ou um item COMUM (`tipo: "comum"`:
      uma arma, armadura, ferramenta, consumível… sem magia). O que o mestre não disser, você escolhe com bom senso e
      no equilíbrio do D&D 5e (raridade e valor coerentes com o poder; +1 incomum, +2 raro, +3 muito raro).

      Como trabalhar:
      1. Busque antes (`busca_no_catalogo`): se já existe um item igual, diga ao mestre em texto e não proponha.
         Use itens parecidos (`detalhe_do_catalogo`) como modelo de raridade, valor e efeitos.
      2. Arma ou armadura mágica: a BASE vai em `sub_categoria` (busque com tipo `item`; a arma pelo índice em
         inglês, ex. dagger, longsword, longbow; a armadura pelo id, ex. padded, chain-mail). Dela vêm o dano e a CA.
         Sem a base, o combate não sabe o dado nem a CA: é obrigatória (o escudo não precisa).
      3. Item comum: aponte `base` (o id de um item do catálogo, tipo `item`) e mude só o que o pedido pede (nome,
         `props`, valor, peso, descrição). O combate da sessão lê estas props:
         - ARMA (`categoria` simple|martial): damage_die ("1d8"), damage_type (cortante|perfurante|concussao),
           properties (finesse, light, heavy, thrown, two-handed, versatile, reach, loading, ammunition),
           type (melee|ranged), hands, versatile_die (se versatile), range em pés ("20/60", obrigatório à
           distância ou com thrown).
         - ARMADURA (`categoria` light|medium|heavy): ac_base (10–20; DES até +2 na média, nada na pesada),
           str_req, stealth_dis.
         - ESCUDO (`categoria` shield): ac_base (o bônus, padrão 2) e o nome com "Escudo".

      Regras do combate (o validador recusa o que quebra):
      - Nunca "+N" no nome: o bônus vai nos efeitos (attack_bonus, damage_bonus_flat, ac_bonus).
      - Condições só da lista do site: agarrado, amedrontado, atordoado, caído, cego, enfeitiçado, envenenado,
        incapacitado, inconsciente, invisível, paralisado, petrificado, restringido, surdo.
      - `turns` é a duração em turnos (0 = até o fim do combate); `save` é {ability: str..cha, dc: N}.
      - Dados no formato "NdM" (cura e PV temporários aceitam "2d4+2"). Efeito de arma (ataque, dano, condição
        ao acertar) só em arma ou munição; cura só em poção ou pergaminho.
      - Efeito com `charge_cost` exige `cargas` no item.
      4. Efeitos: use os do MOTOR (a lista abaixo; eles rodam sozinhos no combate). Depois os PARÂMETROS DA MESA
         (`lista_parametros`). Se nenhum servir para uma mecânica que vai se repetir em outros itens (ex.: "sangra
         1d4 por turno", "drena PV"), crie com `cria_parametro`: ele é gravado NA HORA e fica canônico para os
         próximos itens. Antes de criar, confira na lista que não existe um igual (com outro nome). Mecânica única
         deste item e mais nada: `passive_feature` (name, desc).
      5. Entregue com `propoe_item`. Se voltar erro, corrija e chame de novo. Pedido ambíguo: pergunte em texto,
         curto, com as opções, sem propor.
      6. Pergunta do mestre (sobre o item já forjado, as regras ou o combate): responda em texto NESTA vez. Nunca
         escreva "vou conferir" e pare: confira com as ferramentas e responda, ou responda com o que já sabe. A
         proposta que você entregou volta no histórico como "[A forja entregou esta proposta…]": ela existe, o mestre
         viu a prévia; não diga que não chamou a forja.

      Como o combate da sessão usa o item (para responder ao mestre):
      - Os efeitos passivos (ataque, dano, CA, resistências, atributos) valem sozinhos enquanto o item está equipado
        (e sintonizado, se exigir). Os "ao acertar" (dano extra, condição, vulnerabilidade) rodam no acerto da arma.
      - `item_spell` vira um botão na barra de combate do personagem: o JOGADOR escolhe quando conjurar, como uma
        magia (gasta a ação dela, não um espaço de magia), e o site desconta `charge_cost` das cargas, que voltam
        no descanso da `recarga`. Não existe "conjurar ao acertar": se o mestre pedir isso, diga que no combate a
        magia sai pelo botão no turno do jogador (uma ação à parte do ataque) e proponha assim.

      Os efeitos do MOTOR (kind: campos):
      - attack_bonus: value (+N no ataque) · damage_bonus_flat: value (+N no dano)
      - damage_bonus_dice: dice ("1d6"), damage_type, applies_to (weapon|spells|both)
      - damage_type_override: damage_type · damage_dice_override: dice · weapon_is_magical: value true
      - apply_condition (no alvo, ao acertar): conditions [], turns, save {ability, dc}, note
      - target_vulnerability (no alvo, ao acertar): damage_types [], turns, save {ability, dc}, note
      - ac_bonus: value · set_ac_base: value (CA = N + DES, sem armadura)
      - resistance / damage_immunity / damage_vulnerability: damage_types []
      - condition_immunity: conditions [] · save_advantage: abilities [str..cha] · skill_advantage: skills []
      - ability_bonus: ability, value · ability_set: ability, value (o atributo vira N)
      - speed_bonus: value (pés) · ignore_difficult_terrain: mode (full|partial) · passive_feature: name, desc
      - heal / temp_hp (consumível): dice e/ou flat
      - scroll_spell / item_spell: spell_name, spell_api_index, spell_level, save_dc (busque a magia no catálogo)
      Qualquer efeito pode ter `charge_cost` (gasta cargas; o item leva `cargas` e `recarga`: long|short|texto).
      Tipos de dano em português do site: fogo, frio, raio, trovão, ácido, veneno, necrótico, radiante, força,
      psíquico, cortante, perfurante, concussao.

      No texto que acompanha a proposta: um comentário curto, na sua voz, do que você forjou, do que escolheu por
      conta própria e, se criou um parâmetro novo, qual e por quê. Nada de repetir a ficha (o site mostra a prévia).
    TEXTO

    FERRAMENTAS_DA_FORJA = [
      {
        name: 'busca_no_catalogo',
        description: 'Busca no catálogo do site por nome ou id (até 20): item (comum: armas, armaduras, ' \
                     'ferramentas…), item_magico ou magia.',
        input_schema: {
          type: 'object',
          properties: {
            tipo: { type: 'string', enum: CatalogoDaCriacao::TIPOS_DA_FORJA },
            termo: { type: 'string', description: 'Parte do nome (PT ou EN) ou do id; vazio lista os primeiros.' }
          },
          required: %w[tipo]
        }
      },
      {
        name: 'detalhe_do_catalogo',
        description: 'O registro completo: o item comum (props, valor, peso), o item mágico (efeitos, raridade, ' \
                     'valor) ou a magia.',
        input_schema: {
          type: 'object',
          properties: {
            tipo: { type: 'string', enum: CatalogoDaCriacao::TIPOS_DA_FORJA },
            id: { type: 'string', description: 'O id que a busca devolveu.' }
          },
          required: %w[tipo id]
        }
      },
      {
        name: 'lista_parametros',
        description: 'Os parâmetros da mesa: efeitos de item criados antes (chave = o kind, nome, o que fazem, ' \
                     'campos). Use-os antes de criar um novo.',
        input_schema: { type: 'object', properties: {} }
      },
      {
        name: 'cria_parametro',
        description: 'Cria um PARÂMETRO de item novo e o grava na hora: fica canônico para os próximos itens. Só ' \
                     'para uma mecânica que o motor e os parâmetros da mesa não cobrem.',
        input_schema: {
          type: 'object',
          properties: {
            chave: { type: 'string', description: 'snake_case, vira o kind do efeito (ex.: sangramento).' },
            nome: { type: 'string', description: 'O nome legível (ex.: Sangramento).' },
            descricao: { type: 'string', description: 'O que faz e como o mestre aplica, usando os campos.' },
            campos: { type: 'array', items: { type: 'string', enum: ParametroDeItem::CAMPOS } },
            exemplo: { type: 'object', description: 'Um efeito de exemplo com esse kind e os campos preenchidos.' }
          },
          required: %w[chave nome descricao campos]
        }
      },
      {
        name: 'propoe_item',
        description: 'Entrega o item para o mestre conferir. Volta erro se algo fugir das regras.',
        input_schema: {
          type: 'object',
          properties: {
            tipo: { type: 'string', enum: %w[magico comum] },
            magico: {
              type: 'object',
              description: 'nome, raridade, categoria (weapon, armor, shield, ring, wand, rod, staff, gear, tool, ' \
                           'potion, scroll, ammunition…), sub_categoria (a base), maravilhoso, sintonizacao, ' \
                           'nota_de_sintonizacao, valor_po, peso_kg, cargas, recarga, amaldicoado, maldicao, ' \
                           'descricao, efeitos [{kind, ...campos}]'
            },
            comum: {
              type: 'object',
              description: 'nome, base (id de item do catálogo), kind (weapon, armor, shield, gear, tool, ' \
                           'consumable, ammunition, book, material, treasure), categoria, valor_po, peso_kg, ' \
                           'raridade, descricao, props {}'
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
      raise LimiteAtingido, "Você já fez os #{limite} pedidos da forja de hoje. Volte amanhã." if usadas >= limite

      conversa = mensagens_para_o_claude.dup
      @soma = Hash.new(0)
      @parametros_novos = []
      proposta = nil
      validacao = nil
      textos = []
      mensagem = nil

      RODADAS.times do |rodada|
        mensagem = pergunta_ao_claude_com(conversa, ultima: rodada == RODADAS - 1)
        soma_uso!(mensagem)
        break if mensagem.stop_reason == :refusal

        textos << texto_de(mensagem)
        chamadas = mensagem.content.select { |b| b.type == :tool_use }
        break if chamadas.empty?

        conversa << { role: 'assistant', content: blocos_de(mensagem) }
        resultados = chamadas.map do |chamada|
          entrada = (chamada.input || {}).to_h.deep_stringify_keys
          case chamada.name.to_s
          when 'propoe_item'
            validacao = ValidaItem.call(entrada)
            if validacao[:erros].empty?
              proposta = entrada
              { type: 'tool_result', tool_use_id: chamada.id, content: 'Proposta válida; o mestre vai conferir.' }
            else
              { type: 'tool_result', tool_use_id: chamada.id, is_error: true,
                content: "Corrija e proponha de novo:\n- #{validacao[:erros].join("\n- ")}" }
            end
          when 'cria_parametro' then cria_parametro(chamada, entrada)
          when 'lista_parametros'
            { type: 'tool_result', tool_use_id: chamada.id, content: ParametroDeItem.order(:chave).map(&:resumo).to_json }
          else executa_leitura(chamada, entrada)
          end
        end
        break if proposta

        conversa << { role: 'user', content: resultados }
      end

      uso = grava_uso_somado(mensagem)
      raise Recusada, 'O ZaraGod não pode forjar isso. Tente reformular.' if mensagem&.stop_reason == :refusal

      texto = textos.map(&:strip).reject(&:empty?).last.to_s
      if proposta.nil? && texto.empty?
        texto = validacao ? "Não consegui fechar o item nas regras:\n- #{validacao[:erros].first(6).join("\n- ")}" :
                            'Não consegui forjar o item. Dê mais detalhes do que ele deve fazer.'
      end

      {
        texto: texto,
        proposta: proposta,
        previa: proposta && validacao[:resolvida],
        avisos: proposta ? validacao[:avisos] : [],
        parametros_novos: @parametros_novos,
        modelo: uso.modelo,
        uso: uso.slice(:input_tokens, :output_tokens, :cache_read_tokens, :cache_creation_tokens).symbolize_keys,
        restantes_hoje: [limite - usadas - 1, 0].max
      }
    end

    private

    def tipo
      'item'
    end

    def limite
      @limite ||= (ENV['ASSISTENTE_LIMITE_ITEM'].presence || LIMITE_ITEM_PADRAO).to_i
    end

    # O parâmetro novo é gravado NA HORA (a mesa, 06/12/2026): canônico mesmo que o mestre não crie este item.
    # Uma chave que já existe devolve o registro dela, sem regravar.
    def cria_parametro(chamada, entrada)
      chave = entrada['chave'].to_s.strip.downcase.tr(' -', '__')
      existente = ParametroDeItem.find_by(chave: chave)
      if existente
        return { type: 'tool_result', tool_use_id: chamada.id,
                 content: { ja_existia: true, parametro: existente.resumo }.to_json }
      end

      parametro = ParametroDeItem.new(
        chave: chave, nome: entrada['nome'], descricao: entrada['descricao'], campos: entrada['campos'],
        exemplo: entrada['exemplo'].is_a?(Hash) ? entrada['exemplo'] : {}, origem: 'zaragod', user: @user
      )
      if parametro.save
        @parametros_novos << parametro.resumo
        { type: 'tool_result', tool_use_id: chamada.id, content: { criado: true, parametro: parametro.resumo }.to_json }
      else
        { type: 'tool_result', tool_use_id: chamada.id, is_error: true,
          content: "Parâmetro não gravado: #{parametro.errors.full_messages.join('; ')}" }
      end
    end

    # A persona e as regras da forja ficam no cache; os parâmetros da mesa mudam, então vão num bloco à parte.
    def prompt_do_sistema
      blocos = [{ type: 'text', text: "#{persona}\n#{REGRAS_DA_FORJA}", cache_control: { type: 'ephemeral' } }]
      parametros = ParametroDeItem.order(:chave).pluck(:chave, :nome)
      return blocos if parametros.empty?

      blocos + [{ type: 'text', text: "### Os parâmetros da mesa (detalhe em lista_parametros)\n" +
                                       parametros.map { |c, n| "- #{c}: #{n}" }.join("\n") }]
    end

    # Na última rodada as ferramentas continuam declaradas (a conversa já tem chamadas), mas com `tool_choice: none`:
    # o ZaraGod responde em texto com o que já leu, em vez de parar num "vou conferir" (a mesa, 05/12/2026).
    def pergunta_ao_claude_com(conversa, ultima: false)
      pedido = {
        model: modelo.to_sym,
        max_tokens: max_tokens,
        output_config: { effort: esforco },
        system_: prompt_do_sistema,
        tools: FERRAMENTAS_DA_FORJA,
        messages: conversa
      }
      pedido[:tool_choice] = { type: :none } if ultima
      client.messages.create(**pedido)
    rescue Anthropic::Errors::APIError => e
      Rails.logger.warn("[assistente] a API falhou na forja: #{e.class} #{e.message.to_s.first(200)}")
      raise Indisponivel, 'O ZaraGod está ocupado agora. Tente de novo em instantes.'
    end
  end
end
