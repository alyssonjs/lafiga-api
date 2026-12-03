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
  # - Só leitura: nada aqui grava.
  #
  #   Assistente::DadosDoUsuario.new(user).executa('sessoes', { 'quando' => 'proximas' }) # => Hash (vira JSON)
  class DadosDoUsuario
    LIMITE = 20
    CORTE = 800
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
        description: 'A ficha de um personagem que o usuário pode ver: raça, classes, atributos, PV, XP, talentos, ' \
                     'magias, itens, moedas e as próximas sessões dele.',
        input_schema: {
          type: 'object',
          properties: { personagem_id: { type: 'integer' } },
          required: %w[personagem_id]
        }
      }
    ].freeze

    class NaoEncontrado < StandardError; end

    def initialize(user)
      @user = user
    end

    def executa(nome, entrada)
      case nome.to_s
      when 'sessoes' then sessoes(entrada)
      when 'personagens' then personagens(entrada['termo'])
      when 'ficha_do_personagem' then ficha(entrada['personagem_id'])
      else raise NaoEncontrado, "Ferramenta desconhecida: #{nome}"
      end
    end

    # As próximas sessões para o CONTEXTO (sem a ferramenta): a pergunta mais comum já vem respondida.
    def proximas_sessoes(limite = 6)
      escopo_aberto(Schedule.for_player_index(@user)).chronological.includes(:group, schedule_characters: :character)
                                                     .limit(limite).to_a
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
      return { sessao: sessao_completa(base.find_by(id: e['sessao_id'])) } if e['sessao_id'].present?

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

    def sessao_completa(s)
      raise NaoEncontrado, 'Sessão não encontrada (ou você não pode vê-la).' unless s

      dados = resumo_da_sessao(s).merge(
        resumo: corta(s.summary).presence, xp: s.xp_awarded, destaques: Array(s.highlights).first(10),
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
        proximas_sessoes: c.group_id ? proximas_do_grupo(c.group_id) : []
      ).compact
    end

    def magias(sheet)
      SheetKnownSpell.joins(:sheet_klass).where(sheet_klasses: { sheet_id: sheet.id }).includes(:spell)
                     .map { |k| k.spell&.name }.compact.uniq
    end

    def proximas_do_grupo(group_id)
      escopo_aberto(Schedule.for_player_index(@user).where(group_id: group_id)).chronological.limit(3)
        .map { |s| { id: s.id, titulo: s.title, data: s.date_dimension&.date&.iso8601, hora: s.scheduled_time.presence }.compact }
    end

    def corta(texto)
      limpo = ActionController::Base.helpers.strip_tags(texto.to_s).gsub(/\s+/, ' ').strip
      limpo.length > CORTE ? "#{limpo.first(CORTE)}…" : limpo
    end
  end
end
