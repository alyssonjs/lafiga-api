# BattleMap = mapa tatico (grid + tokens + fog) usado em sessoes.
#
# Modelo de propriedade hibrido:
# - `user`     : owner / criador. Pode editar e deletar.
# - `group`    : opcional. Quando setado, members do grupo enxergam o mapa.
#
# Authorization rules:
# - read  : DM (site-wide) || owner || (group_id present && group.member?(user))
#           || mapa vinculado a Schedule do mesmo grupo de um personagem do user
#           || mapa vinculado a qualquer Schedule (hub: leitura para conta autenticada)
# - write : DM (site-wide) || owner
#
# Validacoes pesadas:
# - cells e matriz [height][width] de strings. Sem isso o front renderiza
#   index out of bounds e crasha ao paintar.
# - tokens precisa ser array (cada token e validado leniente — front e fonte
#   da verdade do shape porque evolui mais rapido que o backend).
class BattleMap < ApplicationRecord
  TERRAIN_TYPES = %w[empty stone grass water lava wood sand wall].freeze
  # hidden_cells = névoa clássica (mapa + tokens ocultos na célula).
  # hidden_tokens = mapa visível; só tokens com centro na célula ficam ocultos (jogador).
  FOG_MODES = %w[hidden_cells hidden_tokens].freeze
  # Fase 2.0 — builder unificado: 'battle' mostra grid por padrão; 'world'
  # esconde (grid vira camada opcional). Default 'battle' = back-compat.
  # Tipo do mapa: organiza a biblioteca e define o padrão do grid no front
  # (área ampla nasce sem grid — ver `isWideAreaMapKind`). Lista aditiva:
  # `battle`/`world` são os originais e continuam válidos.
  # `vila` (09/10, L1.2): a CASCA do mapa de um setor da vila — o conteúdo mora em `mapa_blocos` (ver ARMAZENAMENTOS).
  MAP_KINDS = %w[battle dungeon interior city region world vila].freeze
  # Onde mora o conteúdo do mapa (L1.2; plano B3 e D5): `inteiro` = nas colunas JSON deste registro (o mapa de sempre);
  # `blocos` = em `mapa_blocos`, 40×40 células por bloco, carregados em volta de quem está jogando. Só a vila é em
  # blocos, e a vila é sempre em blocos: um mapa desses nunca tem a matriz `cells`.
  ARMAZENAMENTOS = %w[inteiro blocos].freeze
  # Caps defensivos (front é a fonte da verdade do shape, mas limitamos
  # tamanho p/ proteger o JSONB e o broadcast). Generosos, raramente batidos.
  MAX_LAYERS = 64
  MAX_TERRAIN_LAYERS = 48
  MAX_STAMPS = 4000
  MAX_PATHS = 800
  MAX_DROPPED_PROJECTILES = 200
  MAX_STROKES_PER_LAYER = 2000
  MIN_DIM = 5
  # MAX_DIM = 1000: overworld/regiao inteira como malha unica.
  #
  # A escada do limite conta a historia: 50 era o teto quando o canvas SVG
  # desenhava TODA celula em DOM; virou 200 com o viewport culling; e vai a 1000
  # agora que as respostas de mutacao usam os shapes SLIM (sem `cells`) — sem
  # isso, 1M de celulas na resposta de cada movimento de token derrubaria a mesa.
  #
  # ⚠️ O gargalo restante e a MATRIZ densa `cells` (uma string por celula):
  # 1000x1000 = ~1M entradas, ~9 MB de JSON no load/save COMPLETO do mapa. Mapas
  # desse tamanho so fazem sentido com fundo de imagem + poucas celulas pintadas.
  MAX_DIM = 1000

  # Sessão desta instância, quando o mapa foi carregado dentro de uma mesa.
  # NÃO é coluna: serve para o broadcast saber em qual canal publicar sem
  # precisar mudar as ~15 assinaturas de evento e os ~23 chamadores. Quem
  # carrega o mapa num contexto de sessão marca aqui.
  attr_accessor :session_scope_schedule_id

  belongs_to :user
  belongs_to :group, optional: true
  # o setor da campanha que este mapa desenha (L1.2): o assentamento, a floresta…
  belongs_to :setor, optional: true
  # a CASCA do mundo de um servidor do jogo (DD-150): os coletáveis e as peças do acampamento das contas dele
  belongs_to :servidor, optional: true
  has_many :schedules, dependent: :nullify
  has_many :schedule_battle_maps, dependent: :destroy
  has_many :mapa_blocos, dependent: :delete_all

  # Fase perf — o fundo FULL do mapa passou a viver no Active Storage (antes era
  # base64 inline na coluna text `background_image_url`, que estourava o payload
  # :full — dezenas de MB → serialização de 40s). A coluna legada permanece como
  # fallback até o backfill (rake battle_maps:backfill_background) migrar tudo.
  has_one_attached :background_image
  # Silhueta de TERRA dos mapas importados do Inkarnate (alfa = terra). Semeia
  # a máscara da Ferramenta de Terra: litoral/sombras ficam VIVOS e editáveis
  # sobre a costa importada, e pintar/apagar opera na união — sem ela, todo
  # traço nasce ilhado com "outro litoral" (Láfiga 2.0, 06/09).
  has_one_attached :land_mask

  BACKGROUND_ALLOWED_CONTENT_TYPES = %w[image/png image/jpeg image/webp image/gif].freeze
  BACKGROUND_MAX_BYTES = 25.megabytes

  scope :with_attached_background_image, -> { includes(background_image_attachment: :blob) }

  # === Tabuleiro x mesa ===
  # `tokens` mistura CENÁRIO (objetos da biblioteca, `assetId`) com CRIATURAS
  # (PC/NPC). O cenário é do tabuleiro e viaja com o mapa entre sessões; a
  # criatura é estado de mesa e vive na camada da sessão
  # (`schedule_battle_maps`) — senão duas mesas no mesmo mapa veem os
  # personagens uma da outra.
  def self.creature_token?(token)
    return false unless token.is_a?(Hash)

    # o COMPANHEIRO do personagem (04/10, `companheiroDe`) também é da mesa
    %w[characterId character_id npcId npc_id companheiroDe].any? { |k| token[k].to_s.strip.present? }
  end

  def self.scenery_token?(token)
    token.is_a?(Hash) && !creature_token?(token)
  end

  # Tokens que pertencem ao TABULEIRO (ficam no mapa).
  def scenery_tokens
    Array(tokens).select { |t| self.class.scenery_token?(t) }
  end

  # Tokens que pertencem à MESA (vão para a camada da sessão).
  def creature_tokens
    Array(tokens).select { |t| self.class.creature_token?(t) }
  end

  validates :name, presence: true, length: { maximum: 80 }
  validates :width,  numericality: { only_integer: true, greater_than_or_equal_to: MIN_DIM, less_than_or_equal_to: MAX_DIM }
  validates :height, numericality: { only_integer: true, greater_than_or_equal_to: MIN_DIM, less_than_or_equal_to: MAX_DIM }
  validates :cell_size_px, numericality: { only_integer: true, greater_than_or_equal_to: 8, less_than_or_equal_to: 128 }
  validates :grid_opacity, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 1 }, allow_nil: true
  validates :schema_version, numericality: { only_integer: true, greater_than_or_equal_to: 1 }
  validates :distance_display_unit, inclusion: { in: %w[ft m] }
  validates :fog_mode, inclusion: { in: FOG_MODES }
  validates :map_kind, inclusion: { in: MAP_KINDS }
  validates :armazenamento, inclusion: { in: ARMAZENAMENTOS }
  validate :vila_em_blocos
  # a identidade da geração (C0): a semente e as versões do gerador e dos biomas que fizeram o mapa
  validates :versao_do_gerador, :versao_dos_biomas, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :background_image_pixel_width,
            numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 8192 },
            allow_nil: true
  validates :background_image_pixel_height,
            numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 8192 },
            allow_nil: true
  validate :cell_world_ft_valid
  validate :background_image_valid

  validate :cells_matrix_well_formed
  validate :tokens_well_formed
  validate :fog_well_formed
  validate :walls_well_formed
  validate :measurements_well_formed
  validate :drawings_well_formed
  validate :aoe_placements_well_formed
  validate :player_permissions_well_formed
  # Fase 2.0 — Map Builder (camadas de apresentação aditivas)
  validate :layers_well_formed
  validate :terrain_layers_well_formed
  validate :stamps_well_formed
  validate :paths_well_formed
  validate :map_effects_well_formed
  validate :dropped_projectiles_well_formed

  PLAYER_TOOLS = %w[measure pencil aoe].freeze
  DEFAULT_PLAYER_PERMISSIONS = { 'measure' => true, 'pencil' => false, 'aoe' => true }.freeze
  # Multiplos de 5 ft (1,5 m, 3 m, ...) entre 5 e 50 ft por celula.
  ALLOWED_CELL_WORLD_FT = [5, 10, 15, 20, 25, 30, 35, 40, 45, 50].freeze

  # `visible_to` cobre o caso "qualquer mapa que este user pode ver":
  # - DM ve todos (gerenciamento global)
  # - Player ve os proprios + os compartilhados via group_id (membership pelos
  #   personagens daquele grupo) + mapas referenciados por Schedule daqueles grupos
  #   (ex.: mestre vincula mapa pessoal a uma sessao).
  scope :visible_to, ->(user) {
    return none if user.nil?
    if Group.user_is_dm?(user)
      all
    else
      group_ids = user.characters.distinct.pluck(:group_id).compact
      schedule_map_ids =
        if group_ids.any?
          Schedule.where(group_id: group_ids).where.not(battle_map_id: nil).distinct.pluck(:battle_map_id)
        else
          []
        end

      rel = where(user_id: user.id)
      rel = rel.or(where(group_id: group_ids)) if group_ids.any?
      rel = rel.or(where(id: schedule_map_ids)) if schedule_map_ids.any?
      rel
    end
  }

  scope :recent, -> { order(updated_at: :desc) }

  # o conteúdo mora em `mapa_blocos` (a casca da vila)
  def blocos?
    armazenamento == 'blocos'
  end

  # Os blocos (bc, bl) da casca de um SERVIDOR, criados vazios se ainda não existem (DD-150): o mundo do servidor sai da
  # semente no cliente, e o servidor só guarda o que as contas mudam nele. O mapa de grupo segue como era: o bloco que
  # falta é "fora do mapa". `pares`: [[bc, bl], …]; os de fora do mapa ficam de fora.
  def garante_blocos!(pares)
    return unless servidor_id

    pares.uniq.each do |bc, bl|
      next unless bc >= 0 && bl >= 0 && bc * MapaBloco::LADO < width && bl * MapaBloco::LADO < height
      # o que já existe não passa pelo `create`: a validação de unicidade do `bc` recusaria antes do índice (o 2º pôr
      # no mesmo bloco dava "Bc has already been taken"); a corrida de dois `create` o índice resolve
      next if mapa_blocos.exists?(bc: bc, bl: bl)

      mapa_blocos.create_or_find_by!(bc: bc, bl: bl) { |b| b.terreno = MapaBloco.terreno_vazio(self, bc, bl) }
    end
  end

  def writable_by?(user)
    return false if user.nil?
    Group.user_is_dm?(user) || user_id == user.id
  end

  # Pergunta canonica: "este player pode usar a ferramenta tool no mapa?"
  # DM sempre pode (para nao bloquear preparacao). Caso contrario consulta
  # o toggle player_permissions (default = DEFAULT_PLAYER_PERMISSIONS).
  def players_can?(tool)
    return false unless PLAYER_TOOLS.include?(tool.to_s)
    perms = player_permissions.is_a?(Hash) ? player_permissions : {}
    val = perms[tool.to_s]
    val.nil? ? DEFAULT_PLAYER_PERMISSIONS[tool.to_s] : !!val
  end

  def readable_by?(user)
    return false if user.nil?
    # Mapa na página PÚBLICA: qualquer jogador autenticado lê. É o que faz o
    # mapa-múndi funcionar sem vínculo de grupo/sessão — e o payload já sai sem
    # as notas do mestre (o serializer corta sempre).
    return true if public_listed? || public_main?
    return true if Group.user_is_dm?(user)
    return true if user_id == user.id
    return true if group_id.present? && group&.member?(user)
    return true if servidor_id.present? && servidor&.membro?(user)

    readable_via_linked_schedule?(user) ||
      readable_via_hub_schedule?(user)
  end

  # Deep copy (cells/tokens/fog) para nova posse. Usado ao duplicar mapa na UI
  # e ao continuar mesa entre sessões (`ScheduleContinuity`).
  # `include_tokens: false` cria uma cópia LIMPA do cenário (terreno, fundo,
  # paredes, camadas) sem os tokens do original — usado ao "vincular/importar"
  # um mapa numa sessão, que deve começar sem os tokens de encontros anteriores.
  def self.duplicate_for_user(source, user, name: nil, include_tokens: true)
    raise ArgumentError, 'user obrigatório' if user.nil?

    copy = source.dup
    copy.user_id = user.id
    copy.name = name.presence || "#{source.name} (Copia)"
    copy.cells = deep_dup_nested_arrays(source.cells)
    copy.tokens = include_tokens ? deep_dup_nested_arrays(source.tokens) : []
    copy.fog = source.fog.nil? ? nil : deep_dup_nested_arrays(source.fog)
    # Fase 2.0 — preserva as camadas do builder ao duplicar (evita refs
    # compartilhadas entre origem e cópia, igual a cells/tokens).
    copy.layers = deep_dup_nested_arrays(source.layers)
    copy.terrain_layers = deep_dup_nested_arrays(source.terrain_layers)
    copy.stamps = deep_dup_nested_arrays(source.stamps)
    copy.paths = deep_dup_nested_arrays(source.paths)
    # Regiões acompanham o TABULEIRO — vila e masmorra são cenário, não encontro.
    # Vêm mesmo com `include_tokens: false` (importar mapa numa sessão), e vão
    # deep-dupadas pela mesma razão de cells/layers: `dup` partilharia o array.
    copy.regions = deep_dup_nested_arrays(source.regions)
    copy.map_effects = source.map_effects.respond_to?(:deep_dup) ? source.map_effects.deep_dup : source.map_effects
    copy.dropped_projectiles = include_tokens ? deep_dup_nested_arrays(source.dropped_projectiles) : []
    copy.save!
    # `dup` copia a coluna legada (background_image_url/background_thumbnail) mas
    # NÃO o attachment. Reanexa o MESMO blob na cópia (Active Storage permite 1
    # blob → N attachments → sem duplicar bytes no storage).
    copy.background_image.attach(source.background_image.blob) if source.background_image.attached?
    copy
  end

  # Funde as regiões que chegam do cliente com as que já estão gravadas,
  # PRESERVANDO a nota do mestre.
  #
  # Existe porque o payload do mapa sai daqui sem `dmNotes` (o serializer corta
  # sempre). O cliente, então, nunca tem a nota em mãos — e reenviar as regiões a
  # partir da sua cópia apagaria o que o mestre escreveu. Sem esta fusão, editar
  # o NOME de uma região destruiria a nota secreta dela.
  #
  # Contrato: chave `dmNotes` AUSENTE = mantém a que está gravada; chave presente
  # (mesmo com `null`) = o cliente está a escrever, e vale o que ele mandou.
  def self.merge_incoming_regions(incoming, existing)
    return [] unless incoming.is_a?(Array)

    notas = {}
    Array(existing).each do |r|
      next unless r.is_a?(Hash)
      id = r['id'] || r[:id]
      nota = r['dmNotes'] || r[:dmNotes] || r['dm_notes']
      notas[id.to_s] = nota if id.present? && !nota.nil?
    end

    incoming.filter_map do |raw|
      next unless raw.is_a?(Hash)
      r = raw.transform_keys(&:to_s)
      escreveu_nota = r.key?('dmNotes') || r.key?('dm_notes')
      nota = escreveu_nota ? (r['dmNotes'] || r['dm_notes']) : notas[r['id'].to_s]
      r = r.except('dm_notes')
      nota.nil? ? r.except('dmNotes') : r.merge('dmNotes' => nota)
    end
  end

  def self.deep_dup_nested_arrays(arr)
    return [] if arr.nil?

    arr.map do |row|
      row.is_a?(Array) ? row.dup : (row.respond_to?(:deep_dup) ? row.deep_dup : row.dup)
    end
  end

  private

  # Mapa referenciado por alguma sessão agendada — leitores do hub (não membros).
  def readable_via_hub_schedule?(user)
    return false if user.nil?
    return false unless persisted?

    Schedule.where(battle_map_id: id).exists?
  end

  # Mapa sem `group_id` no BattleMap mas usado numa sessao do grupo do jogador.
  def readable_via_linked_schedule?(user)
    return false unless persisted?

    gids = user.characters.distinct.pluck(:group_id).compact
    return false if gids.empty?

    Schedule.where(battle_map_id: id, group_id: gids).exists?
  end

  # só a vila é em blocos, e a vila é sempre em blocos
  def vila_em_blocos
    return if blocos? == (map_kind == 'vila')

    errors.add(:armazenamento, blocos? ? 'em blocos só para o mapa da vila' : 'o mapa da vila é em blocos')
  end

  def cells_matrix_well_formed
    unless cells.is_a?(Array)
      errors.add(:cells, 'must be an array')
      return
    end
    # o mapa em blocos não tem a matriz: o terreno e os objetos moram em `mapa_blocos` (D5)
    if blocos?
      errors.add(:cells, 'deve ficar vazio num mapa em blocos') unless cells.empty?
      return
    end

    if cells.size != height
      errors.add(:cells, "row count (#{cells.size}) != height (#{height})")
      return
    end

    cells.each_with_index do |row, idx|
      unless row.is_a?(Array)
        errors.add(:cells, "row #{idx} is not an array")
        return
      end
      if row.size != width
        errors.add(:cells, "row #{idx} length (#{row.size}) != width (#{width})")
        return
      end
    end
  end

  def tokens_well_formed
    return if tokens.is_a?(Array)
    errors.add(:tokens, 'must be an array')
  end

  def dropped_projectiles_well_formed
    unless dropped_projectiles.is_a?(Array)
      errors.add(:dropped_projectiles, 'must be an array')
      return
    end
    if dropped_projectiles.size > MAX_DROPPED_PROJECTILES
      errors.add(:dropped_projectiles, "too many (#{dropped_projectiles.size} > #{MAX_DROPPED_PROJECTILES})")
    end
  end

  def fog_well_formed
    return if fog.nil?
    unless fog.is_a?(Array)
      errors.add(:fog, 'must be an array or null')
      return
    end
    return if fog.empty?
    if fog.size != height
      errors.add(:fog, "row count (#{fog.size}) != height (#{height})")
      return
    end
    fog.each_with_index do |row, idx|
      next if row.is_a?(Array) && row.size == width
      errors.add(:fog, "row #{idx} malformed")
      return
    end
  end

  # Cada wall e um hash { 'x' => Int, 'y' => Int, 'side' => 'top'|'left' }
  # com x dentro de [0, width] e y em [0, height] (notar que x ate `width` e
  # valido para arestas left, e y ate `height` para top — convencao de borda).
  def walls_well_formed
    unless walls.is_a?(Array)
      errors.add(:walls, 'must be an array')
      return
    end
    walls.each_with_index do |w, idx|
      unless w.is_a?(Hash)
        errors.add(:walls, "wall #{idx} must be an object")
        return
      end
      x = w['x'] || w[:x]
      y = w['y'] || w[:y]
      side = w['side'] || w[:side]
      unless x.is_a?(Integer) && y.is_a?(Integer) && %w[top left].include?(side.to_s)
        errors.add(:walls, "wall #{idx} malformed (x:#{x.inspect} y:#{y.inspect} side:#{side.inspect})")
        return
      end
      max_x = side.to_s == 'left' ? width : width - 1
      max_y = side.to_s == 'top'  ? height : height - 1
      if x.negative? || x > max_x || y.negative? || y > max_y
        errors.add(:walls, "wall #{idx} out of bounds")
        return
      end
    end
  end

  # Fase E3: regua persistida. Cada item e
  # { id:String, points:[{x:Int,y:Int}+], totalFt:Number, color:String,
  #   label:String?, ownerUserId:Int, createdAt:String }
  def measurements_well_formed
    return if measurements.nil? # column default [] cobre, mas defesa em profundidade
    unless measurements.is_a?(Array)
      errors.add(:measurements, 'must be an array')
      return
    end
    measurements.each_with_index do |m, idx|
      unless m.is_a?(Hash)
        errors.add(:measurements, "item #{idx} must be an object")
        return
      end
      id = m['id'] || m[:id]
      points = m['points'] || m[:points]
      total_ft = m['totalFt'] || m[:totalFt]
      color = m['color'] || m[:color]
      owner = m['ownerUserId'] || m[:ownerUserId]
      unless id.is_a?(String) && color.is_a?(String) && total_ft.is_a?(Numeric) && owner.is_a?(Integer) && points.is_a?(Array) && points.size >= 2
        errors.add(:measurements, "item #{idx} malformed")
        return
      end
      points.each_with_index do |pt, pi|
        unless pt.is_a?(Hash) && (pt['x'] || pt[:x]).is_a?(Integer) && (pt['y'] || pt[:y]).is_a?(Integer)
          errors.add(:measurements, "item #{idx} point #{pi} malformed")
          return
        end
      end
    end
  end

  # Fase E4: lapis persistido. Cada drawing e
  # { id:String, points:[{x:Number,y:Number}+], color:String, widthPx:Number,
  #   ownerUserId:Int, createdAt:String }
  # x/y sao floats (sub-celula) — desenho livre sem snap.
  # Templates de area de efeito confirmados (DM). Mesma convencao camelCase do front.
  def aoe_placements_well_formed
    return if aoe_placements.nil?
    unless aoe_placements.is_a?(Array)
      errors.add(:aoe_placements, 'must be an array')
      return
    end
    shapes = %w[sphere cone cube line cylinder].freeze
    aoe_placements.each_with_index do |p, idx|
      unless p.is_a?(Hash)
        errors.add(:aoe_placements, "item #{idx} must be an object")
        return
      end
      id = p['id'] || p[:id]
      shape = (p['shape'] || p[:shape]).to_s
      size_ft = p['sizeFt'] || p[:sizeFt]
      origin = p['origin'] || p[:origin]
      cells = p['cells'] || p[:cells]
      color = p['color'] || p[:color]
      unless id.is_a?(String) && shapes.include?(shape) && size_ft.is_a?(Numeric) && color.is_a?(String) && origin.is_a?(Hash) && cells.is_a?(Array)
        errors.add(:aoe_placements, "item #{idx} malformed")
        return
      end
      oc = origin['col'] || origin[:col]
      orow = origin['row'] || origin[:row]
      unless oc.is_a?(Integer) && orow.is_a?(Integer)
        errors.add(:aoe_placements, "item #{idx} origin malformed")
        return
      end
      cells.each_with_index do |c, ci|
        unless c.is_a?(Hash) && (c['col'] || c[:col]).is_a?(Integer) && (c['row'] || c[:row]).is_a?(Integer)
          errors.add(:aoe_placements, "item #{idx} cell #{ci} malformed")
          return
        end
      end
    end
  end

  def drawings_well_formed
    return if drawings.nil?
    unless drawings.is_a?(Array)
      errors.add(:drawings, 'must be an array')
      return
    end
    drawings.each_with_index do |d, idx|
      unless d.is_a?(Hash)
        errors.add(:drawings, "item #{idx} must be an object")
        return
      end
      id = d['id'] || d[:id]
      points = d['points'] || d[:points]
      color = d['color'] || d[:color]
      width_px = d['widthPx'] || d[:widthPx]
      owner = d['ownerUserId'] || d[:ownerUserId]
      unless id.is_a?(String) && color.is_a?(String) && width_px.is_a?(Numeric) && owner.is_a?(Integer) && points.is_a?(Array) && points.size >= 2
        errors.add(:drawings, "item #{idx} malformed")
        return
      end
      points.each_with_index do |pt, pi|
        unless pt.is_a?(Hash) && (pt['x'] || pt[:x]).is_a?(Numeric) && (pt['y'] || pt[:y]).is_a?(Numeric)
          errors.add(:drawings, "item #{idx} point #{pi} malformed")
          return
        end
      end
    end
  end

  # Fase E5: { "measure" => bool, "pencil" => bool }. Chaves desconhecidas sao
  # toleradas para forward-compat (se a UI mandar 'spell' algum dia, nao
  # bloqueamos), mas valores precisam ser booleans.
  def player_permissions_well_formed
    return if player_permissions.nil?
    unless player_permissions.is_a?(Hash)
      errors.add(:player_permissions, 'must be an object')
      return
    end
    player_permissions.each do |k, v|
      next if v == true || v == false
      errors.add(:player_permissions, "key #{k} must be boolean")
      return
    end
  end

  def cell_world_ft_valid
    v = cell_world_ft.to_f
    unless ALLOWED_CELL_WORLD_FT.include?(v)
      errors.add(:cell_world_ft, "must be one of #{ALLOWED_CELL_WORLD_FT.join(', ')}")
    end
  end

  # Fundo via Active Storage: valida tipo/tamanho só quando há blob anexado (o
  # fundo é opcional). Fundos podem ser grandes (mapas 8k), daí o teto generoso.
  def background_image_valid
    return unless background_image.attached?

    blob = background_image.blob
    if blob.byte_size.to_i > BACKGROUND_MAX_BYTES
      errors.add(:background_image, "muito grande (máx. #{BACKGROUND_MAX_BYTES / 1.megabyte} MB)")
    end
    unless BACKGROUND_ALLOWED_CONTENT_TYPES.include?(blob.content_type)
      errors.add(:background_image, 'tipo inválido (use PNG, JPEG, WebP ou GIF)')
    end
  end

  # ===== Fase 2.0 — Map Builder =====
  # Validação leniente (front é a fonte da verdade do shape; aqui só evitamos
  # crash do renderer e protegemos JSONB/broadcast com caps). Chaves extras
  # são toleradas p/ forward-compat — mesma filosofia de tokens_well_formed.

  # Registro/ordem-z das camadas: { id:String, type:String, ... }.
  def layers_well_formed
    return if layers.nil?
    unless layers.is_a?(Array)
      errors.add(:layers, 'must be an array')
      return
    end
    if layers.size > MAX_LAYERS
      errors.add(:layers, "too many (#{layers.size} > #{MAX_LAYERS})")
      return
    end
    layers.each_with_index do |l, idx|
      id = l.is_a?(Hash) ? (l['id'] || l[:id]) : nil
      type = l.is_a?(Hash) ? (l['type'] || l[:type]) : nil
      unless id.is_a?(String) && type.is_a?(String)
        errors.add(:layers, "item #{idx} malformed")
        return
      end
    end
  end

  # Brush layers (textura tile + máscara vetorial):
  # { id:String, assetId:String?, strokes:Array, ... }
  def terrain_layers_well_formed
    return if terrain_layers.nil?
    unless terrain_layers.is_a?(Array)
      errors.add(:terrain_layers, 'must be an array')
      return
    end
    if terrain_layers.size > MAX_TERRAIN_LAYERS
      errors.add(:terrain_layers, "too many (#{terrain_layers.size} > #{MAX_TERRAIN_LAYERS})")
      return
    end
    terrain_layers.each_with_index do |tl, idx|
      unless tl.is_a?(Hash)
        errors.add(:terrain_layers, "item #{idx} must be an object")
        return
      end
      id = tl['id'] || tl[:id]
      strokes = tl['strokes'] || tl[:strokes]
      unless id.is_a?(String) && (strokes.nil? || strokes.is_a?(Array))
        errors.add(:terrain_layers, "item #{idx} malformed")
        return
      end
      if strokes.is_a?(Array) && strokes.size > MAX_STROKES_PER_LAYER
        errors.add(:terrain_layers, "item #{idx} too many strokes (#{strokes.size} > #{MAX_STROKES_PER_LAYER})")
        return
      end
    end
  end

  # Object layer — objetos livres: { id:String, assetId:String, x:Number, y:Number, ... }
  def stamps_well_formed
    return if stamps.nil?
    unless stamps.is_a?(Array)
      errors.add(:stamps, 'must be an array')
      return
    end
    if stamps.size > MAX_STAMPS
      errors.add(:stamps, "too many (#{stamps.size} > #{MAX_STAMPS})")
      return
    end
    stamps.each_with_index do |s, idx|
      unless s.is_a?(Hash)
        errors.add(:stamps, "item #{idx} must be an object")
        return
      end
      id = s['id'] || s[:id]
      asset_id = s['assetId'] || s[:assetId]
      x = s['x'] || s[:x]
      y = s['y'] || s[:y]
      unless id.is_a?(String) && asset_id.is_a?(String) && x.is_a?(Numeric) && y.is_a?(Numeric)
        errors.add(:stamps, "item #{idx} malformed")
        return
      end
    end
  end

  # Rios/estradas/trilhas: { id:String, kind:String, points:Array, widthPx:Number, ... }
  def paths_well_formed
    return if paths.nil?
    unless paths.is_a?(Array)
      errors.add(:paths, 'must be an array')
      return
    end
    if paths.size > MAX_PATHS
      errors.add(:paths, "too many (#{paths.size} > #{MAX_PATHS})")
      return
    end
    paths.each_with_index do |p, idx|
      unless p.is_a?(Hash)
        errors.add(:paths, "item #{idx} must be an object")
        return
      end
      id = p['id'] || p[:id]
      points = p['points'] || p[:points]
      unless id.is_a?(String) && points.is_a?(Array)
        errors.add(:paths, "item #{idx} malformed")
        return
      end
    end
  end

  # Efeitos globais (vinheta/grão/papel/iluminação/colorGrade): só um objeto
  # de params. Sem arrays/pixels — leniente quanto às chaves.
  def map_effects_well_formed
    return if map_effects.nil?
    return if map_effects.is_a?(Hash)

    errors.add(:map_effects, 'must be an object')
  end
end
