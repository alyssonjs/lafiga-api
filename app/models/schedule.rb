class Schedule < ApplicationRecord
  # `reserved` (data já confirmada) e `waiting` (à espera) preexistem;
  # os três últimos formam o ciclo de vida operacional da sessão.
  enum status: {
    reserved: 0,
    waiting: 1,
    in_progress: 2,
    completed: 3,
    cancelled: 4
  }

  belongs_to :date_dimension
  # Opcional no nível da associação para permitir sessões-fantasma de teste
  # (sandbox) sem grupo; sessões reais continuam exigindo grupo via a validação
  # condicional `group presence unless sandbox_session?` abaixo.
  belongs_to :group, optional: true
  belongs_to :battle_map, optional: true
  belongs_to :created_by_user, class_name: 'User', optional: true

  # Mapas VINCULADOS à sessão. O mapa ATIVO (o que os jogadores veem agora)
  # continua sendo `battle_map_id` — ver CreateScheduleBattleMaps.
  has_many :schedule_battle_maps, -> { ordered }, dependent: :destroy
  has_many :linked_battle_maps, through: :schedule_battle_maps, source: :battle_map

  has_many :schedule_characters, dependent: :destroy
  has_many :characters, through: :schedule_characters
  has_many :campaign_notes, dependent: :nullify

  # Realtime session resources (Fase 1 — combate server-authoritative).
  has_one  :combat_state,        dependent: :destroy
  has_many :combat_npcs,         dependent: :destroy
  has_many :session_logs,        dependent: :destroy
  has_many :session_feed_items,  dependent: :delete_all

  LINKED_NPC_CHARACTER_IDS_COL = 'linked_npc_character_ids'.freeze
  DM_TEMP_NPC_CHARACTER_IDS_COL = 'dm_temp_npc_character_ids'.freeze
  COMBAT_GROUPS_COL = 'combat_groups'.freeze
  COMBAT_GROUP_MEMBER_TYPES = %w[character combat_npc].freeze
  SCHEDULING_BLOCKING_STATUSES = %w[reserved waiting in_progress].freeze
  # O MODO da mesa (L0.8; plano B3): a sessão de CAMPANHA (a de sempre, com o Mestre), a mesa da VILA (o jogo
  # persistente), a MISSÃO (um contrato) e o ENCONTRO (o combate automático). Só a campanha ocupa o "slot único" do
  # grupo e do criador e dispara os pushes de sessão: as outras convivem com ela.
  MODOS = %w[campanha vila missao encontro].freeze
  MODO_CAMPANHA = 'campanha'.freeze

  # Coluna JSONB opcional até `db:migrate`; evita NoMethodError se o deploy
  # adiantar o código sem o schema.
  def self.supports_linked_npc_sheet_ids?
    attribute_names.include?(LINKED_NPC_CHARACTER_IDS_COL)
  end

  def self.supports_dm_temp_npc_character_ids?
    attribute_names.include?(DM_TEMP_NPC_CHARACTER_IDS_COL)
  end

  # @return [Array<Integer>]
  def linked_npc_sheet_ids_normalized
    return [] unless self.class.supports_linked_npc_sheet_ids?

    Array(linked_npc_character_ids).map(&:to_i).reject(&:zero?).uniq
  end

  # @return [Array<Integer>]
  def dm_temp_npc_character_ids_normalized
    return [] unless self.class.supports_dm_temp_npc_character_ids?

    Array(dm_temp_npc_character_ids).map(&:to_i).reject(&:zero?).uniq
  end

  def self.supports_combat_groups?
    attribute_names.include?(COMBAT_GROUPS_COL)
  end

  # Normaliza o jsonb `combat_groups` para o shape que o front consome (chaves
  # camelCase preservadas, pois é um blob opaco). Descarta grupos/membros mal
  # formados. Membership por id ESTÁVEL: memberType 'character' → Character.id;
  # 'combat_npc' → CombatNpc.id. Sem coluna/dado → objeto vazio.
  # @return [Hash{'groups'=>Array, 'members'=>Array}]
  def combat_groups_normalized
    return { 'groups' => [], 'members' => [] } unless self.class.supports_combat_groups?

    raw = combat_groups.is_a?(Hash) ? combat_groups.deep_stringify_keys : {}

    groups = Array(raw['groups']).filter_map do |g|
      next unless g.is_a?(Hash)
      h = g.stringify_keys
      id = h['id'].to_s.strip
      next if id.empty?
      { 'id' => id, 'name' => h['name'].to_s, 'color' => h['color'].to_s }
    end
    valid_group_ids = groups.map { |g| g['id'] }.to_set

    members = Array(raw['members']).filter_map do |m|
      next unless m.is_a?(Hash)
      h = m.stringify_keys
      group_id = h['groupId'].to_s.strip
      member_id = h['memberId'].to_s.strip
      member_type = h['memberType'].to_s.strip
      next if group_id.empty? || member_id.empty?
      next unless valid_group_ids.include?(group_id)
      next unless COMBAT_GROUP_MEMBER_TYPES.include?(member_type)
      row = { 'groupId' => group_id, 'memberType' => member_type, 'memberId' => member_id }
      prev = h['prevGroupId'].to_s.strip
      row['prevGroupId'] = prev unless prev.empty?
      row
    end

    { 'groups' => groups, 'members' => members }
  end

  validates :status, :date_dimension_id, :title, presence: true
  # Sessão real exige grupo; sandbox (teste do DM) pode nascer sem grupo.
  validates :group, presence: true, unless: :sandbox_session?
  validates :xp_awarded, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :modo, inclusion: { in: MODOS }, if: -> { self.class.supports_modo? }
  validates :scheduled_time,
            format: { with: /\A([01]?\d|2[0-3]):[0-5]\d\z/, message: "deve estar no formato HH:MM" },
            allow_blank: true
  validate  :highlights_must_be_well_formed
  validate  :unique_active_slot_per_group
  validate  :unique_active_slot_per_creator
  before_validation :normalize_highlights

  HIGHLIGHT_TYPES = %w[combat narrative discovery social].freeze
  after_commit :broadcast_created, on: :create
  after_commit :broadcast_updated, on: :update
  after_commit :broadcast_destroyed, on: :destroy

  # Sessões em que `character_id` participa via ScheduleCharacter.
  scope :for_character, ->(character_id) {
    joins(:schedule_characters).where(schedule_characters: { character_id: character_id })
  }

  # Index do hub (GET /player/schedules): as sessões que dizem respeito a esta
  # conta —
  #   * grupos onde tem personagem;
  #   * grupos que MESTRA (`groups.dm_user_id`), sem exigir personagem;
  #   * sessões em que um personagem seu está anexado (`schedule_characters`);
  #   * papel de DM/Admin vê todas (`Group.user_is_dm?`), a mesma autoridade
  #     global que mapa, fichas, combate e o feed já usam.
  #
  # ⚠️ REGRESSÃO CORRIGIDA: a versão anterior olhava SÓ para os grupos onde a
  # conta tinha personagem. Como Mestre não costuma ter PC na própria mesa, o
  # index voltava VAZIO para ele — e o bloco "Sessões anteriores — notas do
  # mestre" da tela da sessão, que se alimenta desta listagem, dizia "nenhuma
  # sessão concluída anterior" mesmo com sessões concluídas na campanha.
  #
  # `dm_notes` continua redigido POR VIEWER no serializer: aparecer na lista
  # não é ver o segredo.
  def self.for_player_index(user)
    return none if user.nil?
    return non_sandbox if Group.user_is_dm?(user)

    gids = (
      user.characters.where.not(group_id: nil).distinct.pluck(:group_id) +
      user.owned_groups.pluck(:id)
    ).uniq

    ids = []
    ids.concat(where(group_id: gids).pluck(:id)) if gids.any?
    cids = user.character_ids
    if cids.any?
      ids.concat(
        joins(:schedule_characters)
          .where(schedule_characters: { character_id: cids })
          .distinct
          .pluck(:id),
      )
    end
    ids.any? ? non_sandbox.where(id: ids.uniq) : none
  end

  # Hub / GET index (jogador não-DM global, escopo amplo — usado em autorizações
  # de mutations): sessões dos grupos onde tem personagem + grupos que detém como
  # mestre da mesa + sessões em que um personagem seu está em schedule_characters.
  # Para o index de listagem, prefira `for_player_index`.
  def self.for_hub_player(user)
    return all if Group.user_is_dm?(user)

    gids = (user.groups.distinct.pluck(:id) + user.owned_groups.distinct.pluck(:id)).uniq
    ids = []
    ids.concat(where(group_id: gids).pluck(:id)) if gids.any?
    ids.concat(
      joins(:schedule_characters)
        .where(schedule_characters: { character_id: user.character_ids })
        .distinct
        .pluck(:id),
    )
    where(id: ids.uniq)
  end

  # Sessões cronologicamente ordenadas (ASC) — usado pela timeline da campanha.
  scope :chronological, -> { joins(:date_dimension).order('date_dimensions.date ASC, schedules.scheduled_time ASC NULLS LAST') }
  # O INVERSO exato da `chronological` (a sessão sem horário conta como o fim do dia, como na timeline), com o id de
  # desempate — para pegar a ÚLTIMA com `.first`. ⚠️ `.chronological.last` dá 500: o Rails não inverte `NULLS LAST`
  # sozinho (ActiveRecord::IrreversibleOrderError — o "Onde paramos" e a timeline caíam em prod, 05/10).
  scope :reverse_chronological, lambda {
    joins(:date_dimension).order(Arel.sql('date_dimensions.date DESC, schedules.scheduled_time DESC NULLS FIRST, schedules.id DESC'))
  }
  scope :active,        -> { where.not(status: :cancelled) }
  # Sessões que ocupam o "slot único" de agendamento. Sandbox (teste do DM) NÃO
  # bloqueia a agenda real, por isso o `.non_sandbox`.
  scope :blocking_new_schedule, -> { where(status: SCHEDULING_BLOCKING_STATUSES).non_sandbox.de_campanha }
  scope :concluded,     -> { where(status: :completed) }

  # Sessões-fantasma de teste do DM. Guard de coluna (como os jsonb) evita erro
  # se o deploy adiantar o código sem o `db:migrate` da coluna `sandbox`.
  def self.supports_sandbox?
    column_names.include?('sandbox')
  end

  # Só sessões reais (exclui as sandbox). No-op se a coluna ainda não existe.
  scope :non_sandbox, -> { supports_sandbox? ? where(sandbox: false) : all }

  # O modo (L0.8), com o mesmo guard de coluna do `sandbox`: sem a coluna, toda mesa é de campanha.
  def self.supports_modo?
    column_names.include?('modo')
  end

  scope :de_campanha, -> { supports_modo? ? where(modo: MODO_CAMPANHA) : all }

  def de_campanha?
    !self.class.supports_modo? || modo == MODO_CAMPANHA
  end
  # Sessões de teste de um DM específico (usadas na lista "Sessões de teste").
  scope :sandbox_of,  ->(user) { supports_sandbox? && user ? where(sandbox: true, created_by_user_id: user.id) : none }

  # Marca a sessão como em andamento e registra o início.
  # Idempotente: chamadas repetidas não sobrescrevem `started_at`.
  def start!
    return self if in_progress?
    raise StateError, "Sessão já concluída" if completed?
    raise StateError, "Sessão cancelada" if cancelled?

    update!(status: :in_progress, started_at: started_at || Time.current)
    self
  end

  # Conclui a sessão e distribui XP a todos os personagens vinculados.
  # `xp` é opcional; quando informado sobrescreve `xp_awarded`.
  # `highlights` opcional: substitui completamente a lista existente para
  # alimentar a Timeline do Hub. Aceita array de hashes `{text, type}`.
  def complete!(xp: nil, summary: nil, highlights: nil)
    raise StateError, "Sessão já concluída" if completed?
    raise StateError, "Sessão cancelada" if cancelled?

    transaction do
      attrs = { status: :completed, ended_at: Time.current }
      attrs[:started_at] = Time.current if started_at.blank?
      attrs[:xp_awarded] = xp.to_i if xp.present?
      attrs[:summary]    = summary if summary.present?
      attrs[:highlights] = highlights unless highlights.nil?
      update!(attrs)

      award = xp_awarded.to_i
      if award.positive?
        # Atualiza o XP de cada Sheet vinculada à sessão. Evitamos `update_all`
        # para que callbacks futuros (p. ex. recompute de proficiência) rodem.
        characters.includes(:sheet).find_each do |character|
          sheet = character.sheet
          next unless sheet
          sheet.update!(experience_points: sheet.experience_points.to_i + award)
        end
      end
    end
    self
  end

  # Cancela a sessão. Não distribui XP. Libera o slot do grupo nesse dia
  # (o partial unique index ignora canceladas, então a próxima reserva passa).
  def cancel!(reason: nil)
    return self if cancelled?
    raise StateError, "Sessão já concluída" if completed?

    attrs = { status: :cancelled }
    attrs[:summary] = reason if reason.present?
    update!(attrs)
    self
  end

  # Recap consolidado: aproveita o que a sessão já registrou para alimentar a
  # próxima ("Onde paramos?"). Usado pelo endpoint de timeline e pelo card
  # de criação de nova sessão do mesmo grupo.
  def recap_payload
    {
      id: id,
      title: title,
      summary: summary,
      highlights: Array(highlights),
      ended_at: ended_at,
      date: date_dimension&.date,
      xp_awarded: xp_awarded.to_i,
    }
  end

  class StateError < StandardError; end

  # Pode VER esta sessão? Usado pelo canal do mapa e pelo `schedule_id` do
  # GET do mapa (a camada da mesa: tokens, névoa, medidas).
  # A mesa de campanha é ASSISTÍVEL: o espectador (conta sem PC no grupo) lê a
  # camada como lê a sessão (`schedules#show`) e o mapa (`readable_via_hub_schedule?`);
  # sem isto ele via o mapa de fábrica, sem os PCs (02/12). Escrever continua
  # restrito (`for_hub_player`, `move_token`). A sandbox do Mestre segue fechada.
  def viewable_by?(user)
    return false if user.nil?
    return true if Group.user_is_dm?(user)
    return true unless sandbox_session?
    return true if group&.owned_by?(user)
    return true if created_by_user_id == user.id

    gids = user.characters.where.not(group_id: nil).distinct.pluck(:group_id)
    group_id.present? && gids.include?(group_id)
  end

  # Cancelamento: mestre (papel site-wide DM/Admin) ou jogador com personagem
  # em `schedule_characters` para esta sessão.
  def cancellable_by?(user)
    return false if user.nil?
    return true if Group.user_is_dm?(user)

    cids = user.respond_to?(:character_ids) ? user.character_ids : user.characters.ids
    return false if cids.blank?

    schedule_characters.exists?(character_id: cids)
  end

  private

  # Normaliza `highlights` em uma lista de hashes `{text, type}` com chaves
  # string. Aceita array de strings (cada item vira `{text:, type: 'narrative'}`)
  # e descarta entradas vazias. Garante consistência entre o que vem do controller
  # (parâmetros HTTP) e o que persistimos no banco.
  def normalize_highlights
    return if highlights.nil?
    raw = highlights.is_a?(Array) ? highlights : []

    self.highlights = raw.map do |item|
      next nil if item.nil?

      hash =
        if item.is_a?(Hash)
          item.transform_keys(&:to_s)
        elsif item.is_a?(String)
          { 'text' => item }
        else
          {}
        end

      text = hash['text'].to_s.strip
      next nil if text.empty?

      type = hash['type'].to_s.downcase
      type = 'narrative' unless HIGHLIGHT_TYPES.include?(type)
      { 'text' => text, 'type' => type }
    end.compact
  end

  def highlights_must_be_well_formed
    return if highlights.nil?
    unless highlights.is_a?(Array)
      errors.add(:highlights, 'deve ser uma lista')
      return
    end
    highlights.each_with_index do |item, idx|
      unless item.is_a?(Hash) && item['text'].is_a?(String) && item['text'].strip.present?
        errors.add(:highlights, "item #{idx} inválido (texto obrigatório)")
      end
    end
  end

  # true se esta é uma sessão-fantasma de teste (coluna presente + flag on).
  def sandbox_session?
    self.class.supports_sandbox? && sandbox?
  end

  # Garante que o mesmo grupo não pode ter duas sessões marcadas para acontecer.
  # Sessões-fantasma (sandbox) e concluídas/canceladas liberam o grupo (status
  # fora de SCHEDULING_BLOCKING_STATUSES).
  def unique_active_slot_per_group
    return if sandbox_session?
    return unless de_campanha? # a mesa da vila (e as outras) convive com a sessão de campanha (L0.8)
    return unless SCHEDULING_BLOCKING_STATUSES.include?(status)
    return if group_id.blank?

    conflict = self.class.blocking_new_schedule
                  .where(group_id: group_id)
                  .where.not(id: id)
                  .exists?
    if conflict
      errors.add(:base, "Este grupo já possui uma sessão marcada para acontecer.")
    end
  end

  # Um mesmo usuário não pode manter duas sessões não canceladas no mesmo dia,
  # mesmo em grupos diferentes. Sessões canceladas liberam o dia.
  def unique_active_slot_per_creator
    return if sandbox_session?
    return unless de_campanha?
    return unless SCHEDULING_BLOCKING_STATUSES.include?(status)
    return if created_by_user_id.blank? || date_dimension_id.blank?

    conflict = self.class.blocking_new_schedule
                  .where(created_by_user_id: created_by_user_id, date_dimension_id: date_dimension_id)
                  .where.not(id: id)
                  .exists?
    if conflict
      errors.add(:base, "Você já possui uma sessão ativa nesta data.")
    end
  end

  def broadcast_created
    ActionCable.server.broadcast(
      "group_#{group_id}_schedules",
      { event: 'created', schedule: ScheduleSerializer.serialize(self, include_dm_notes: false) },
    )
    Rails.logger.info({ event: 'schedule.created', schedule_id: id, group_id: group_id, date_dimension_id: date_dimension_id }.to_json)
  end

  def broadcast_updated
    ActionCable.server.broadcast(
      "group_#{group_id}_schedules",
      { event: 'updated', schedule: ScheduleSerializer.serialize(self, include_dm_notes: false) },
    )
    Rails.logger.info({ event: 'schedule.updated', schedule_id: id, group_id: group_id, date_dimension_id: date_dimension_id }.to_json)
  end

  def broadcast_destroyed
    ActionCable.server.broadcast("group_#{group_id}_schedules", { event: 'destroyed', schedule_id: id })
    Rails.logger.info({ event: 'schedule.destroyed', schedule_id: id, group_id: group_id, date_dimension_id: date_dimension_id }.to_json)
  end
end
