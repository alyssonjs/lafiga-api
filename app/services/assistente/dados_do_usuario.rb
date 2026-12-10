# frozen_string_literal: true

module Assistente
  # As LEITURAS do ZaraGod no chat (03/12/2026): o que o usuário pode ver no site, pelas MESMAS permissões das telas.
  # O Claude chama estas ferramentas quando a pergunta precisa de um dado que não está no contexto.
  #
  # - Sessões: `Schedule.for_player_index` (o hub/calendário): os grupos onde tem personagem, os grupos que mestra,
  #   as sessões com um personagem dele; DM/Admin vê todas (menos as sandbox). As `dm_notes` só pela regra do
  #   `ScheduleSerializer.dm_notes_visible_to_user?` (DM/Admin ou o dono da campanha).
  # - Personagens e fichas: o escopo do `player/characters#show`: os próprios; DM/Admin vê todos. As `dm_notes` do
  #   personagem nunca entram.
  # - Grava só no diário da campanha (`anota_na_campanha`, `atualiza_nota`), pelas regras do `player/campaign_notes`;
  #   desde 03/12 a ferramenta só PROPÕE e o "Confirmar" do chat grava (`#confirma_diario`).
  #
  #   Assistente::DadosDoUsuario.new(user).executa('sessoes', { 'quando' => 'proximas' }) # => Hash (vira JSON)
  class DadosDoUsuario
    LIMITE = 20
    CORTE = 800
    CORTE_INTEIRO = 6_000 # o resumo da sessão para a crônica (`inteiro: true`)
    STATUS_ABERTOS = %w[reserved waiting in_progress].freeze

    FERRAMENTAS = [
      {
        name: 'sessoes',
        description: 'As sessões de jogo que o usuário pode ver (as mesmas do calendário dele; o mestre vê todas). ' \
                     'Use para "qual a próxima sessão", "quando joga o personagem X", "o que houve na sessão Y", ' \
                     '"quais sessões estão marcadas". Até 20, pela data.',
        input_schema: {
          type: 'object',
          properties: {
            quando: { type: 'string', enum: %w[proximas passadas todas],
                      description: 'proximas = de hoje em diante e ainda abertas (padrão); passadas = antes de hoje ' \
                                   'ou concluídas; todas.' },
            de: { type: 'string', description: 'Data inicial AAAA-MM-DD (opcional).' },
            ate: { type: 'string', description: 'Data final AAAA-MM-DD (opcional).' },
            personagem_id: { type: 'integer', description: 'Só as sessões do grupo deste personagem (opcional).' },
            sessao_id: { type: 'integer', description: 'Uma sessão só, com o resumo e os destaques (opcional).' }
          }
        }
      },
      {
        name: 'personagens',
        description: 'Busca personagens que o usuário pode ver: os dele; o mestre vê os de todos. Devolve id, nome, ' \
                     'dono, grupo e nível.',
        input_schema: {
          type: 'object',
          properties: { termo: { type: 'string', description: 'Parte do nome; vazio lista os primeiros.' } }
        }
      },
      {
        name: 'ficha_do_personagem',
        description: 'A ficha COMPLETA de um personagem que o usuário pode ver: raça, classes e subclasses, atributos, ' \
                     'PV, XP, talentos, magias, itens, moedas, as próximas sessões e, em `calculado`, o que a ficha ' \
                     'da tela calcula: recursos de classe com total/gasto/restante (pontos de chi, fúria, inspiração, ' \
                     'feitiçaria…), espaços de magia e os gastos, condições, exaustão, concentração, CA, ' \
                     'deslocamento, sentidos, salvaguardas, proficiências, traços, características de classe e ' \
                     'subclasse, conjuração e companheiros.',
        input_schema: {
          type: 'object',
          properties: { personagem_id: { type: 'integer' } },
          required: %w[personagem_id]
        }
      }
    ].freeze

    # O CATÁLOGO DO JOGO (10/12): tudo o que a mesa pôs no site — classes, subclasses (as da lista estendida também),
    # raças, sub-raças, antecedentes, talentos, magias, itens mágicos e monstros. Só leitura, a mesma do criador.
    FERRAMENTAS_DO_CATALOGO = [
      {
        name: 'busca_no_catalogo',
        description: 'Busca no catálogo do JOGO (o que a mesa cadastrou no site, inclusive a lista estendida) por ' \
                     'nome ou id, até 20. A subclasse também pela classe ("monge" lista as do monge). Devolve id e nome.',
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
        description: 'Tudo de um registro do catálogo: a classe (características por nível, perícias, subclasses, ' \
                     'magia), a subclasse (características e regras de cada nível), a raça e a sub-raça (traços, ' \
                     'bônus, idiomas), o antecedente (característica, perícias, traços de personalidade), a magia, ' \
                     'o talento, o item mágico, o monstro. Use antes de responder sobre regras de algo do jogo.',
        input_schema: {
          type: 'object',
          properties: {
            tipo: { type: 'string', enum: CatalogoDaCriacao::TIPOS },
            id: { type: 'string', description: 'O id que a busca devolveu (ou o nome exato).' }
          },
          required: %w[tipo id]
        }
      }
    ].freeze

    # O DIÁRIO DA CAMPANHA (03/12): ler e anotar, sempre UM grupo por vez (nunca misturar campanhas).
    # Ler: os grupos que ele vê (onde tem personagem, os que mestra; DM/Admin todos) e só as notas
    # `CampaignNote.visible_to`. Anotar: o jogador SÓ nos grupos onde tem personagem (a regra do
    # `player/campaign_notes#create`); DM/Admin em qualquer um. Só do mestre e fixar: só DM/Admin.
    TIPOS = { 'nota' => 'note', 'resumo' => 'recap', 'lore' => 'lore', 'npc' => 'npc', 'local' => 'location',
              'missao' => 'quest' }.freeze

    FERRAMENTAS_DO_DIARIO = [
      {
        name: 'notas_da_campanha',
        description: 'O diário de UMA campanha (grupo): as anotações que o usuário pode ver e os resumos e destaques ' \
                     'das sessões desse grupo. Use para lembrar o que o grupo descobriu e para montar um resumo da ' \
                     'trama. Nunca junte grupos diferentes. Com `sessao_id`, só as notas e o resumo dessa sessão; ' \
                     'com `inteiro: true`, o resumo da sessão sem corte (para escrever a crônica dela).',
        input_schema: {
          type: 'object',
          properties: {
            grupo_id: { type: 'integer' },
            tipo: { type: 'string', enum: TIPOS.keys, description: 'Só deste tipo (opcional).' },
            termo: { type: 'string', description: 'Parte do título ou do texto (opcional).' },
            sessao_id: { type: 'integer', description: 'Só desta sessão (opcional).' },
            inteiro: { type: 'boolean', description: 'O resumo das sessões sem o corte curto.' }
          },
          required: %w[grupo_id]
        }
      },
      {
        name: 'anota_na_campanha',
        description: 'PROPÕE uma anotação no diário de UMA campanha (grupo); grava só quando a pessoa clicar em ' \
                     '"Confirmar" no chat. Use quando ela pedir para anotar, salvar ou guardar algo (uma pista, um ' \
                     'NPC, um lugar, uma missão, um resumo). Só nos grupos onde ela pode anotar.',
        input_schema: {
          type: 'object',
          properties: {
            grupo_id: { type: 'integer' },
            titulo: { type: 'string' },
            texto: { type: 'string', description: 'O conteúdo, fiel ao que a pessoa disse (Markdown).' },
            tipo: { type: 'string', enum: TIPOS.keys, description: 'nota (padrão), resumo, lore, npc, local, missao.' },
            sessao_id: { type: 'integer', description: 'A sessão DESTE grupo (opcional; padrão: a em andamento).' },
            so_do_mestre: { type: 'boolean', description: 'Só o mestre vê (só o mestre pode marcar).' },
            fixar: { type: 'boolean', description: 'Fixa no topo (só o mestre pode).' }
          },
          required: %w[grupo_id titulo texto]
        }
      },
      {
        name: 'atualiza_nota',
        description: 'PROPÕE mudar uma anotação do diário: acrescenta ao fim (padrão) ou substitui o texto; grava ' \
                     'só no "Confirmar" do chat. O jogador só muda as próprias.',
        input_schema: {
          type: 'object',
          properties: {
            nota_id: { type: 'integer' },
            titulo: { type: 'string' },
            texto: { type: 'string' },
            modo: { type: 'string', enum: %w[acrescenta substitui] }
          },
          required: %w[nota_id texto]
        }
      }
    ].freeze

    TODAS_AS_FERRAMENTAS = (FERRAMENTAS + FERRAMENTAS_DO_CATALOGO + FERRAMENTAS_DO_DIARIO + AgendaDoUsuario::FERRAMENTAS +
                            WikiDoMestre::FERRAMENTAS).freeze

    class NaoEncontrado < StandardError; end

    # As ações do diário que o "Confirmar" grava (POST /api/v1/assistente/confirmar).
    ACOES_DO_DIARIO = %w[anota atualiza_nota].freeze
    CAMPOS_DO_DIARIO = %w[grupo_id titulo texto tipo sessao_id so_do_mestre fixar nota_id modo].freeze

    # `imagens`: as imagens anexadas nesta pergunta (`Anexos#imagens`), para a wiki trocar `anexo:N` pela URL.
    def initialize(user, imagens: {})
      @user = user
      @imagens = imagens || {}
    end

    def executa(nome, entrada)
      case nome.to_s
      when 'sessoes' then sessoes(entrada)
      when 'personagens' then personagens(entrada['termo'])
      when 'ficha_do_personagem' then ficha(entrada['personagem_id'])
      when 'busca_no_catalogo' then CatalogoDaCriacao.busca(entrada['tipo'], entrada['termo'])
      when 'detalhe_do_catalogo' then CatalogoDaCriacao.detalhe(entrada['tipo'], entrada['id'])
      when 'notas_da_campanha' then notas_da_campanha(entrada)
      when 'anota_na_campanha' then propoe_no_diario('anota', entrada)
      when 'atualiza_nota' then propoe_no_diario('atualiza_nota', entrada)
      when *AgendaDoUsuario::NOMES then AgendaDoUsuario.new(@user).executa(nome.to_s, entrada)
      when *WikiDoMestre::NOMES then WikiDoMestre.new(@user, imagens: @imagens).executa(nome.to_s, entrada)
      else raise NaoEncontrado, "Ferramenta desconhecida: #{nome}"
      end
    end

    # O clique no "Confirmar" de uma anotação proposta: tudo é validado de novo, com quem clica, e agora grava.
    def confirma_diario(proposta)
      e = (proposta.respond_to?(:to_unsafe_h) ? proposta.to_unsafe_h : proposta.to_h).deep_stringify_keys
      acao = e['acao'].to_s
      raise NaoEncontrado, 'Proposta inválida.' unless ACOES_DO_DIARIO.include?(acao)

      send(acao, e.slice(*CAMPOS_DO_DIARIO), grava: true)
    end

    # As próximas sessões para o CONTEXTO (sem a ferramenta): a pergunta mais comum já vem respondida.
    def proximas_sessoes(limite = 6)
      escopo_aberto(Schedule.for_player_index(@user)).chronological.includes(:group, schedule_characters: :character)
                                                     .limit(limite).to_a
    end

    # Os grupos que ele VÊ (onde tem personagem e os que mestra) e onde pode ANOTAR (onde tem personagem).
    def grupos_visiveis
      mestre? ? Group.all : Group.where(id: @user.characters.select(:group_id)).or(Group.where(dm_user_id: @user.id))
    end

    def grupos_onde_anota
      mestre? ? Group.all : Group.where(id: @user.characters.select(:group_id))
    end

    def self.linha_da_sessao(s)
      quem = s.schedule_characters.map { |sc| sc.character&.name }.compact
      "- #{s.title} (id #{s.id}): #{s.date_dimension&.date&.strftime('%d/%m/%Y')}" \
        "#{s.scheduled_time.present? ? " às #{s.scheduled_time}" : ''}, #{s.status}" \
        "#{s.group ? ", grupo #{s.group.name}" : ''}#{quem.any? ? ", personagens: #{quem.join(', ')}" : ''}"
    end

    private

    def mestre?
      @mestre = Group.user_is_dm?(@user) if @mestre.nil?
      @mestre
    end

    def escopo_aberto(base)
      base.joins(:date_dimension).where(status: STATUS_ABERTOS).where('date_dimensions.date >= ?', Date.current)
    end

    def sessoes(e)
      base = Schedule.for_player_index(@user)
      if e['sessao_id'].present?
        limite = ActiveModel::Type::Boolean.new.cast(e['inteiro']) ? CORTE_INTEIRO : CORTE
        return { sessao: sessao_completa(base.find_by(id: e['sessao_id']), limite) }
      end

      if e['personagem_id'].present?
        personagem = personagens_visiveis.find_by(id: e['personagem_id'])
        raise NaoEncontrado, 'Personagem não encontrado (ou você não pode vê-lo).' unless personagem
        return { sessoes: [], aviso: 'O personagem não está em nenhum grupo.' } if personagem.group_id.blank?

        base = base.where(group_id: personagem.group_id)
      end

      base = case e['quando'].to_s
             when 'passadas'
               base.joins(:date_dimension).where('date_dimensions.date < ? OR schedules.status IN (?)', Date.current,
                                                 Schedule.statuses.values_at('completed', 'cancelled'))
             when 'todas' then base.joins(:date_dimension)
             else escopo_aberto(base)
             end
      base = base.where('date_dimensions.date >= ?', Date.parse(e['de'])) if e['de'].present?
      base = base.where('date_dimensions.date <= ?', Date.parse(e['ate'])) if e['ate'].present?

      ordem = e['quando'].to_s == 'passadas' ? 'date_dimensions.date DESC' : 'date_dimensions.date ASC'
      lista = base.includes(:group, :date_dimension, schedule_characters: :character)
                  .order(Arel.sql("#{ordem}, schedules.id")).limit(LIMITE)
      { hoje: Date.current.iso8601, sessoes: lista.map { |s| resumo_da_sessao(s) } }
    rescue Date::Error
      raise NaoEncontrado, 'Data inválida: use AAAA-MM-DD.'
    end

    def resumo_da_sessao(s)
      {
        id: s.id, titulo: s.title, data: s.date_dimension&.date&.iso8601, hora: s.scheduled_time.presence,
        status: s.status, modo: s.try(:modo), grupo: s.group&.name,
        personagens: s.schedule_characters.map { |sc| sc.character&.name }.compact,
        descricao: corta(s.description).presence
      }.compact
    end

    def sessao_completa(s, limite = CORTE)
      raise NaoEncontrado, 'Sessão não encontrada (ou você não pode vê-la).' unless s

      dados = resumo_da_sessao(s).merge(
        resumo: corta(s.summary, limite).presence, xp: s.xp_awarded, destaques: Array(s.highlights).first(10),
        inicio: s.started_at&.iso8601, fim: s.ended_at&.iso8601
      ).compact
      dados[:notas_do_mestre] = corta(s.dm_notes) if s.dm_notes.present? && ScheduleSerializer.dm_notes_visible_to_user?(@user, s)
      dados
    end

    def personagens_visiveis
      mestre? ? Character.all : @user.characters
    end

    def personagens(termo)
      base = personagens_visiveis.includes(:user, :group, :sheet)
      base = base.where('characters.name ILIKE ?', "%#{Character.sanitize_sql_like(termo.to_s.strip)}%") if termo.present?
      { personagens: base.order(updated_at: :desc).limit(LIMITE).map do |c|
        { id: c.id, nome: c.name, dono: c.user&.username, grupo: c.group&.name, nivel: c.sheet&.current_level,
          rascunho: c.draft? || nil }.compact
      end }
    end

    def ficha(id)
      c = personagens_visiveis
          .includes(:user, :group, sheet: [:race, :sub_race, :alignment, :background, :feats, :sheet_items,
                                           { sheet_klasses: %i[klass sub_klass] }])
          .find_by(id: id)
      raise NaoEncontrado, 'Personagem não encontrado (ou você não pode vê-lo).' unless c

      dados = { id: c.id, nome: c.name, dono: c.user&.username, grupo: c.group&.name, historia: corta(c.background).presence }
      f = c.sheet
      return dados.compact.merge(ficha: nil) unless f

      dados.merge(
        raca: [f.race&.name, f.sub_race&.name].compact.join(' / '),
        classes: f.sheet_klasses.map { |sk| { classe: sk.klass&.name, subclasse: sk.sub_klass&.name, nivel: sk.level }.compact },
        nivel: f.current_level, xp: f.experience_points,
        pv: { atual: f.hp_current, maximo: f.hp_max, temporario: f.temp_hp },
        atributos: %i[str dex con int wis cha].index_with { |a| f.public_send(a) },
        antecedente: f.background&.name, alinhamento: f.alignment&.name, talentos: f.feats.map(&:name),
        magias: magias(f), moedas: f.coins,
        itens: f.sheet_items.sort_by { |i| [i.equipped ? 0 : 1, i.position.to_i] }.first(60).map do |i|
          { nome: i.item_name, qtd: i.quantity, equipado: i.equipped || nil }.compact
        end,
        proximas_sessoes: c.group_id ? proximas_do_grupo(c.group_id) : [],
        calculado: ficha_calculada(f)
      ).compact
    end

    CORTE_DA_DESCRICAO = 400

    # O que a FICHA da tela mostra, calculado pelo mesmo `CharacterSheetSummaryService` (10/12): os recursos de
    # classe com o total, o gasto e o que resta (chi, fúria, inspiração…), os espaços de magia, o estado da mesa
    # (condições, exaustão, concentração, dados de vida), CA, deslocamento, sentidos, salvaguardas, proficiências,
    # traços, características de classe e subclasse, conjuração e companheiros. Sem `sync` (só lê, nada grava).
    def ficha_calculada(sheet)
      r = CharacterSheetSummaryService.call(sheet_id: sheet.id, sync: false).result
      return nil unless r.is_a?(Hash)

      estado = (r[:runtime_state] || {}).except(:updated_at, 'updated_at')
      {
        recursos_de_classe: (r[:resources] || {}).transform_values do |v|
          v.is_a?(Hash) && v[:total] ? v.merge(restante: [v[:total].to_i - v[:used].to_i, 0].max) : v
        end,
        estado_na_mesa: estado,
        ca: r.dig(:equipment, :ac),
        bonus_de_proficiencia: r[:prof_bonus],
        atributos: r.dig(:abilities, :scores), modificadores: r.dig(:abilities, :mods),
        deslocamento: r[:movement], sentidos: r[:senses], salvaguardas: r[:saving_throws],
        proficiencias: r[:proficiencies],
        conjuracao: r[:conjuration],
        tracos: Array(r[:traits]).map { |t| { nome: t[:name], descricao: corta_em(t[:description]) } },
        caracteristicas: Array(r[:features]).map do |t|
          { nome: t[:name], nivel: t[:level], origem: t[:source].presence, descricao: corta_em(t[:desc] || t[:description]) }.compact
        end,
        antecedente: r[:background].is_a?(Hash) ? r[:background].slice(:name, :feature, :personality_traits, :ideals, :bonds, :flaws) : nil,
        talentos: Array(r[:feats]).map { |t| t.is_a?(Hash) ? (t[:name] || t['name']) : t },
        equipado: r.dig(:equipment, :equipped),
        armas_naturais: r[:natural_weapons].presence,
        companheiros: r[:companions].presence,
        ajustes_do_mestre: r[:dm_overrides].presence
      }.compact
    rescue StandardError => e
      Rails.logger.warn("[Assistente] ficha calculada #{sheet.id}: #{e.class}: #{e.message}")
      nil
    end

    def corta_em(texto, limite = CORTE_DA_DESCRICAO)
      limpo = ActionController::Base.helpers.strip_tags(texto.to_s).gsub(/\s+/, ' ').strip
      limpo.length > limite ? "#{limpo.first(limite)}…" : limpo
    end

    def magias(sheet)
      SheetKnownSpell.joins(:sheet_klass).where(sheet_klasses: { sheet_id: sheet.id }).includes(:spell)
                     .map { |k| k.spell&.name }.compact.uniq
    end

    def proximas_do_grupo(group_id)
      escopo_aberto(Schedule.for_player_index(@user).where(group_id: group_id)).chronological.limit(3)
        .map { |s| { id: s.id, titulo: s.title, data: s.date_dimension&.date&.iso8601, hora: s.scheduled_time.presence }.compact }
    end

    def grupo_visivel!(id)
      grupos_visiveis.find_by(id: id) || raise(NaoEncontrado, 'Grupo não encontrado (ou você não pode vê-lo).')
    end

    def notas_da_campanha(e)
      grupo = grupo_visivel!(e['grupo_id'])
      notas = grupo.campaign_notes.visible_to(@user).includes(:user, :schedule)
      notas = notas.where(kind: TIPOS.fetch(e['tipo'].to_s)) if TIPOS.key?(e['tipo'].to_s)
      if e['termo'].present?
        termo = "%#{CampaignNote.sanitize_sql_like(e['termo'].to_s.strip)}%"
        notas = notas.where('campaign_notes.title ILIKE :t OR campaign_notes.body ILIKE :t', t: termo)
      end
      sessoes = grupo.schedules.joins(:date_dimension).where.not(summary: [nil, '']).or(
        grupo.schedules.joins(:date_dimension).where("schedules.highlights <> '[]'::jsonb")
      ).order('date_dimensions.date DESC').limit(10)
      if e['sessao_id'].present?
        notas = notas.where(schedule_id: e['sessao_id'])
        sessoes = sessoes.where(id: e['sessao_id'])
      end
      limite = ActiveModel::Type::Boolean.new.cast(e['inteiro']) ? CORTE_INTEIRO : CORTE
      {
        grupo: { id: grupo.id, nome: grupo.name, diario: caminho_do_diario(grupo) },
        notas: notas.pinned_first.limit(60).map { |n| nota_em_json(n) },
        sessoes: sessoes.map do |s|
          { id: s.id, titulo: s.title, data: s.date_dimension&.date&.iso8601, resumo: corta(s.summary).presence,
            destaques: Array(s.highlights).first(10).presence }.compact
        end
      }
    end

    def nota_em_json(n)
      { id: n.id, titulo: n.title.presence, tipo: TIPOS.key(n.kind) || n.kind, texto: n.body.to_s.first(3000),
        autor: n.user&.username, sessao: n.schedule&.title, so_do_mestre: n.visibility_dm_only? || nil,
        fixada: n.pinned || nil, atualizada: n.updated_at.to_date.iso8601 }.compact
    end

    # O diário pelo modelo só PROPÕE (03/12/2026, como a agenda e a Wiki): valida sem gravar e devolve o cartão.
    def propoe_no_diario(acao, entrada)
      limpa = entrada.to_h.deep_stringify_keys.slice(*CAMPOS_DO_DIARIO).reject { |_, v| v.nil? || v == '' }
      { tipo: 'diario', proposta: limpa.merge('acao' => acao), resumo: send(acao, limpa, grava: false),
        aviso: 'Nada foi gravado ainda: a pessoa confirma no botão do chat.' }
    end

    def anota(e, grava:)
      grupo = grupos_onde_anota.find_by(id: e['grupo_id'])
      unless grupo
        raise NaoEncontrado, 'Você só pode anotar nas campanhas onde tem personagem. Grupos onde pode: ' \
                             "#{grupos_onde_anota.limit(10).map { |g| "#{g.name} (id #{g.id})" }.join(', ').presence || 'nenhum'}."
      end

      nota = grupo.campaign_notes.new(
        user: @user, title: e['titulo'].to_s.strip.first(200), body: e['texto'].to_s.strip,
        kind: TIPOS.fetch(e['tipo'].to_s, 'note'), schedule: sessao_do_grupo(grupo, e['sessao_id']),
        visibility: mestre? && e['so_do_mestre'] ? :dm_only : :group, pinned: mestre? && e['fixar'] ? true : false
      )
      raise NaoEncontrado, nota.errors.full_messages.to_sentence unless nota.valid?
      return "Anotar \"#{nota.title.presence || 'sem título'}\" no diário de #{grupo.name}." unless grava

      nota.save!
      { gravada: nota_em_json(nota), grupo: grupo.name, caminho: caminho_do_diario(grupo, nota.schedule) }
    end

    # O Diário da Campanha mora na página da SESSÃO (/sessions/:id), não na do grupo (03/12/2026): a da nota, senão a
    # em andamento, senão a última do grupo; sem sessão nenhuma, o grupo.
    def caminho_do_diario(grupo, sessao = nil)
      sessao ||= grupo.schedules.non_sandbox.where(status: 'in_progress').order(updated_at: :desc).first ||
                 grupo.schedules.non_sandbox.active.reverse_chronological.first
      sessao ? "/sessions/#{sessao.id}#diario" : "/groups/#{grupo.id}"
    end

    # A sessão tem que ser DESTE grupo; sem id, a em andamento dele (se houver).
    def sessao_do_grupo(grupo, sessao_id)
      if sessao_id.present?
        grupo.schedules.find_by(id: sessao_id) || raise(NaoEncontrado, 'Essa sessão não é deste grupo.')
      else
        grupo.schedules.where(status: 'in_progress').order(updated_at: :desc).first
      end
    end

    def atualiza_nota(e, grava:)
      nota = CampaignNote.where(group_id: grupos_onde_anota.select(:id)).visible_to(@user).find_by(id: e['nota_id'])
      raise NaoEncontrado, 'Nota não encontrada (ou você não pode mudá-la).' unless nota
      raise NaoEncontrado, 'Você só pode mudar as suas próprias notas.' unless mestre? || nota.user_id == @user.id

      texto = e['texto'].to_s.strip
      corpo = e['modo'].to_s == 'substitui' ? texto : [nota.body.to_s.strip.presence, texto].compact.join("\n\n")
      nota.title = e['titulo'].to_s.strip.first(200) if e['titulo'].present?
      nota.body = corpo
      raise NaoEncontrado, nota.errors.full_messages.to_sentence unless nota.valid?
      unless grava
        jeito = e['modo'].to_s == 'substitui' ? 'Trocar o texto de' : 'Acrescentar à'
        return "#{jeito} nota \"#{nota.title.presence || "##{nota.id}"}\" no diário de #{nota.group.name}."
      end

      nota.save!
      { atualizada: nota_em_json(nota), grupo: nota.group.name, caminho: caminho_do_diario(nota.group, nota.schedule) }
    end

    def corta(texto, limite = CORTE)
      limpo = ActionController::Base.helpers.strip_tags(texto.to_s).gsub(/\s+/, ' ').strip
      limpo.length > limite ? "#{limpo.first(limite)}…" : limpo
    end
  end
end
