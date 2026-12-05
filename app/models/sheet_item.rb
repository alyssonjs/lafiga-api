class SheetItem < ApplicationRecord
  belongs_to :sheet
  belongs_to :item, optional: true

  # ── Slots aceitos ─────────────────────────────────────────────────
  # Slots clássicos (combate / armadura)
  COMBAT_SLOTS    = %w[main_hand off_hand armor shield].freeze
  # Slots de acessório (Fase 2.1) — desbloqueiam itens como anel da
  # vontade, manopla da força, manto de resistência, botas aladas, etc.
  # ring_left/ring_right permitem ATÉ 2 anéis equipados simultaneamente.
  # `face` (rosto: máscara, óculos) entrou em 29/08; `circlet` foi FUNDIDO em
  # `helmet` na mesma data (cabeça inteira: elmo, chapéu, tiara). Medido antes:
  # zero linhas persistidas e zero catálogo usavam `circlet` — a fusão é só de
  # vocabulário, e `canonicalize_legacy_slot` cobre cliente da janela de deploy.
  # `belt_leg_left`/`belt_leg_right` (02/09): CINTO DE PERNA, um por perna. É
  # cinto de verdade — mesmo ponteiro, mesma contagem de vagas — mas vestido
  # noutro lugar e com vocação MAIS ESTREITA: só arma pequena e consumível.
  # Slots próprios (e não um segundo item no slot `belt`) porque o personagem
  # usa os três ao mesmo tempo: cinturão na cintura e um coldre em cada perna.
  # `clothing` (16/09): ROUPA. Vestia-se no slot `armor` ("o torso"), e o Sirius
  # não conseguia usar a Cota de Malha E a roupa de frio — equipar uma pedia para
  # tirar a outra. Roupa não dá CA: é casa própria, ao lado da armadura.
  ACCESSORY_SLOTS = %w[
    ring_left ring_right amulet cloak boots helmet gloves belt
    face earrings bracelet_left bracelet_right
    belt_leg_left belt_leg_right
    clothing
  ].freeze
  # Slots de cinto de PERNA — a vocação estreita olha para cá.
  LEG_BELT_SLOTS = %w[belt_leg_left belt_leg_right].freeze
  # Slots de utilidade — nao existem no PHB, sao HOUSERULE desta mesa.
  # `quiver` guarda municao; `instrument` da lugar ao instrumento musical, que
  # nas regras e FERRAMENTA (PHB cap. 5) e nao tem casa nenhuma. A mesa quis um
  # lugar para ele; para o bardo, e o instrumento que serve de foco de conjuracao.
  # `bag` (29/08): a BOLSA equipada — houserule como os outros dois.
  # `back` (Costas) recebe o que se carrega às costas: aljava OU bolsa — uma
  # coisa de cada vez, como no corpo. Fundiu os antigos `quiver` e `bag`
  # (30/08); a escolha não aperta o arqueiro porque o CINTO tem slot livre que
  # aceita aljava, então mochila nas costas + aljava na cintura é possível.
  UTILITY_SLOTS   = %w[back instrument].freeze
  # PEÇAS DE ARMADURA (04/10, a mesa: "slots de vestimenta e slots de armadura — os de armadura sobrescrevem os de
  # vestimenta"): além do `armor` (o PEITORAL, que com o escudo é o único que dá CA), uma casa por parte do corpo — o
  # elmo AO LADO do chapéu (`helmet`), a manopla ao lado da luva, o escarpe ao lado da bota. Não mexem na CA; no boneco
  # do mapa, a armadura da parte vai por cima da vestimenta dela. O item declara a casa no catálogo (`equip_slot`).
  ARMOR_PIECE_SLOTS = %w[armor_head armor_shoulders armor_arms armor_hands armor_legs armor_feet].freeze
  ALL_SLOTS       = (COMBAT_SLOTS + ACCESSORY_SLOTS + ARMOR_PIECE_SLOTS + UTILITY_SLOTS).freeze

  # Slot legado → canônico, num lugar SÓ: o `equip` dos dois controllers valida
  # o param ANTES do modelo, então cada porta precisa da mesma tradução — e uma
  # cópia por porta é como a próxima fusão de slot quebra só metade delas.
  SLOT_ALIASES = {
    'circlet' => 'helmet',
    # Costas: aljava e bolsa disputavam duas casas e passaram a disputar uma.
    'quiver' => 'back',
    'bag' => 'back',
  }.freeze

  def self.canonicalize_slot(value)
    v = value.to_s
    SLOT_ALIASES.fetch(v, v)
  end

  validates :sheet_id, presence: true
  validates :item_name, presence: true
  validates :quantity, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :slot, inclusion: { in: ALL_SLOTS, allow_nil: true,
                                message: "deve ser um destes: #{ALL_SLOTS.join(', ')}" }
  validate  :validate_equipment_proficiency
  validate  :consumivel_em_vaga_um_por_vez, if: :quantity_changed?
  validate  :cabe_nas_maos_que_sobram

  before_validation :canonicalize_legacy_slot
  before_validation :resolve_catalog_item
  before_destroy :release_ammunition_contents, if: :quiver?
  before_destroy :release_bag_contents, if: :bag?
  before_destroy :release_belt_contents, if: :belt?
  before_destroy :release_bag_slot_contents, if: :bag_with_slots?
  before_destroy :release_coin_pouch
  before_save :sanitize_slot
  after_save  :enforce_slot_exclusivity_and_conflicts

  # ── Empilhamento de itens idênticos ────────────────────────────────
  # Chaves de `props_json` que representam ESTADO POR-INSTÂNCIA (não atributo do
  # tipo do item): cargas atuais de varinha/cajado, sintonização, usos restantes.
  # Itens que carregam qualquer uma NÃO empilham — duas varinhas 7/7 são duas
  # instâncias com contadores independentes, não uma pilha de 2 com 1 contador.
  # `pact_weapon` entra aqui pelo mesmo motivo de `attuned`: é a MARCA de uma
  # instância. Sem ela na lista, duas espadas longas idênticas empilhariam e a
  # arma de pacto viraria "2 espadas, uma delas de pacto" — sem dizer qual.
  PER_INSTANCE_PROP_KEYS = %w[charges attuned uses uses_remaining uses_left pact_weapon].freeze
  # O que um RECIPIENTE DE LÍQUIDO guarda (o Barril): { 'name', 'amount_l' },
  # por linha — cada barril tem o seu. Pesa junto, `LIQUID_KG_PER_L` por litro
  # (decisão do mestre em 14/09/2026).
  LIQUID_PROP = 'liquid'.freeze
  LIQUID_KG_PER_L = 1.0
  AMMUNITION_CONTAINER_PROP = 'quiver_sheet_item_id'.freeze
  # Item guardado DENTRO de uma bolsa da mesma ficha. Mesmo desenho da aljava,
  # da montaria e da carroça: o item nunca sai da ficha — a localização é um
  # PONTEIRO. Bolsa dentro de bolsa é uma linha de bolsa com este ponteiro
  # (ciclo barrado no `StowInBagService`).
  BAG_CONTAINER_PROP = 'bag_sheet_item_id'.freeze
  BELT_CONTAINER_PROP = 'belt_sheet_item_id'.freeze
  # Slot EXTERNO da bolsa: preso POR FORA, não guardado dentro. Ponteiro
  # próprio porque são dois sítios diferentes — o que está no bolso de fora
  # não conta para a capacidade em kg, conta para a contagem de slots.
  BAG_SLOT_CONTAINER_PROP = 'bag_slot_sheet_item_id'.freeze
  # Item guardado NA MONTARIA. Aponta o `id` do companion (jsonb
  # `sheets.companions`), nao um sheet_item — a montaria nao e um item.
  MOUNT_CONTAINER_PROP = 'mount_companion_id'.freeze

  # Ponto único de criação com empilhamento, ATÔMICO e serializado por ficha.
  # Trava a `sheet` (FOR UPDATE) para evitar corrida read-then-write em
  # double-submit / POSTs paralelos (duas adições virariam 2 linhas ou perderiam
  # a soma). `item.validate` (que dispara `resolve_catalog_item` → ItemResolver,
  # com escrita no catálogo) roda DENTRO da transação para não deixar `Item`
  # órfão em caso de rollback. Retorna `[record, created_bool]`.
  def self.stack_or_create!(item)
    sheet = item.sheet || Sheet.find(item.sheet_id)
    sheet.with_lock do
      item.validate
      raise ActiveRecord::RecordInvalid, item if item.errors.any?

      existing = stackable_match_for(item)
      if existing
        existing.update!(quantity: existing.quantity.to_i + item.quantity.to_i)
        next [existing, false]
      end

      item.position = next_position_for(item.sheet_id) if item.position.blank?
      item.save!
      [item, true]
    end
  end

  # Próxima posição livre (fim da lista) para a bolsa da ficha. Ordenamos sempre
  # por `position, id`, então itens novos vão para o fim.
  def self.next_position_for(sheet_id)
    (where(sheet_id: sheet_id).maximum(:position) || 0) + 1
  end

  # Procura um SheetItem JÁ existente, NÃO-equipado e idêntico ao `item`
  # (recém-construído) para somar `quantity` em vez de criar uma linha nova.
  # "Idêntico" =
  #   • não-equipado e SEM estado por-instância (cargas/sintonia/usos);
  #   • mesma origem `source` E não-`dm_grant` (itens do DM têm fluxo próprio de
  #     auditoria no endpoint `grant`, com scoping por source — não mesclar aqui);
  #   • mesmo catálogo (`item_index`, resolvido por `resolve_catalog_item`),
  #     OU mesmo `item_name` (case-insensitive) + `category` quando custom;
  #   • `props_json` equivalente E `notes` equivalente (nil/'' contam como iguais).
  # Bug: "Poção de Cura" adicionada 2× virava 2 linhas em vez de somar.
  def self.stackable_match_for(item)
    return nil if item.nil? || item.equipped?
    return nil if item.sheet_id.blank?
    return nil if per_instance_state?(item.props_json)
    # ⚠️ RECIPIENTE nunca empilha. Cada aljava é única: guarda uma munição
    # diferente, em quantidade diferente, e a munição aponta para o ID DELA
    # (`quiver_sheet_item_id`). Numa linha "Aljava ×2" as duas viram o mesmo id
    # — equipar uma equipava as duas, e não havia onde pendurar dois conteúdos.
    #
    # ⚠️ Bolsa entra pela CAPACIDADE DECLARADA, nunca pelo nome. O `bag?` tem um
    # leitor tolerante por nome ("bolsa", "sacola") que serve para achar a
    # bolsa avulsa do mestre — e que no banco de dev casa com "bolsa PO x120",
    # que é dinheiro. Barrar o empilhamento dela transformaria uma linha de
    # moedas em 120 linhas.
    return nil if container_instance?(item)
    # Itens do DM (dm_grant) têm fluxo de empilhamento próprio (scoped por source)
    # no endpoint `grant`; o create genérico não deve mesclar com/para essa pilha.
    return nil if item.source.to_s == 'dm_grant'

    scope = where(sheet_id: item.sheet_id, equipped: false)
              .where.not(source: 'dm_grant')
              .where(source: item.source)
    scope = scope.where.not(id: item.id) if item.persisted?

    candidates =
      if item.item_index.present?
        scope.where(item_index: item.item_index)
      else
        name = item.item_name.to_s.strip
        return nil if name.empty?
        rel = scope.where(item_id: nil).where('LOWER(item_name) = ?', name.downcase)
        item.category.present? ? rel.where(category: item.category) : rel.where(category: nil)
      end

    want = normalize_stack_props(item.props_json)
    want_notes = item.notes.to_s.strip
    candidates.order(:id).detect do |c|
      next false if container_instance?(c) # simétrico: nem virar pilha, nem entrar numa
      normalize_stack_props(c.props_json) == want && c.notes.to_s.strip == want_notes
    end
  end

  # nil/{} e chaves com valor nil são tratados como hash vazio para comparação.
  def self.normalize_stack_props(props)
    h = props.is_a?(Hash) ? props : {}
    h.reject { |_, v| v.nil? }.stringify_keys
  end

  # true quando `props_json` carrega estado por-instância (cargas/sintonia/usos)
  # que não pode ser compartilhado numa pilha.
  # RECIPIENTE por INSTÂNCIA: guarda um conteúdo próprio, então duas unidades
  # nunca são a mesma linha. Aljava pelo leitor tolerante (o conceito é antigo
  # e muita ficha só tem o nome); bolsa e algibeira SÓ pela capacidade
  # declarada — ver a nota em `stackable_match_for` sobre a "bolsa PO".
  def self.container_instance?(item)
    return false unless item
    item.quiver? || item.bag_capacity_kg.to_f.positive? || item.coin_container? || item.liquid_container?
  rescue NameError
    false
  end

  def self.per_instance_state?(props)
    h = props.is_a?(Hash) ? props.stringify_keys : {}
    PER_INSTANCE_PROP_KEYS.any? { |k| !h[k].nil? && h[k] != false }
  end

  # Serialização canônica usada pelo frontend (CharacterBag/HubBag).
  # Mantém o mesmo shape que `EquipmentProfileService#as_json` para que o
  # mapper único `mapApiInventoryItem` funcione tanto vindo do GET character
  # quanto dos endpoints `/sheet_items`.
  def as_inventory_json
    weapon_props = begin
      EquipmentRules.weapon_props(self)
    rescue NameError
      nil
    end
    # Slot declarado no catálogo (vestuário criado pelo mestre). Quando presente,
    # o front usa ELE em vez de inferir o slot pelo nome do item.
    catalog_equip_slot = begin
      EquipmentRules.equip_slot(self)
    rescue NameError
      nil
    end
    # Sela/barda/alforje/freio: o slot da MONTARIA é do catálogo, não da
    # instância. Sem isto o item na mochila não aparece no seletor da montaria.
    catalog_mount_props = begin
      EquipmentRules.mount_props(self)
    rescue NameError
      nil
    end
    # Peças do personagem LPC do mapa declaradas no catálogo (02/10). Ausente = o front deduz do tipo do item.
    catalog_lpc_pecas = begin
      EquipmentRules.lpc_pecas(self)
    rescue NameError
      nil
    end

    {
      id: id,
      index: item_index,
      name: item_name,
      category: category,
      # Verdade do CATÁLOGO, quando o item está ligado a um `Item`.
      #
      # `category` acima é TEXTO copiado no momento da compra, e 74% das linhas
      # reais têm lixo lá (nil, 'background', 'class') — o front caía numa regex
      # de NOME para decidir a gaveta da bolsa. Com estes dois campos ele resolve
      # 36% do inventário pela origem, e a regex vira o fallback que deveria ser.
      catalog_kind: item&.kind,
      catalog_category: item&.category,
      quantity: quantity,
      equipped: equipped,
      slot: slot,
      source: source,
      props: props_json,
      weapon_props: weapon_props,
      equip_slot: catalog_equip_slot,
      mount_props: catalog_mount_props,
      lpc_pecas: catalog_lpc_pecas,
      # Recipiente de munição: o que aceita e quanto cabe. Do CATÁLOGO — sem
      # isto o front não sabe desenhar "12 / 20" nem qual munição oferecer.
      ammunition_container_props: ammunition_container_props,
      # PESO da linha, pela MESMA conta que valida a capacidade da bolsa.
      #
      # Faltava, e o front caía em `props_json['weight_lb']` — prop que só
      # existe em quem a gravou na compra. Sete itens de uma mochila apareciam
      # com peso "—" e a barra dizia 10 kg enquanto o servidor somava 15: a
      # tela recusava um movimento que ela própria dizia caber. Uma fonte para
      # os dois lados, na convenção do LIVRO (kg × 2), como o resto da ficha.
      weight_lb: begin
        EquipmentRules.item_weight_lb(self)
      rescue NameError
        nil
      end,
      # Capacidade da BOLSA (kg, canônico do banco). O ponteiro de conteúdo
      # (`bag_sheet_item_id`) já viaja dentro de `props`.
      bag_capacity_kg: (bag_capacity_kg if bag_capacity_kg.positive?),
      # Quantas MOEDAS a algibeira leva (catálogo). As moedas guardadas NÃO
      # viajam aqui: vivem na lista de algibeiras da ficha, ligadas por
      # `sheet_item_id` — a mesma que a carteira lê. Duas cópias divergiriam
      # no primeiro movimento.
      coin_capacity: (coin_capacity if coin_capacity.positive?),
      # Quantos LITROS o recipiente leva (catálogo). O conteúdo desta linha
      # (`liquid`: nome e litros) já viaja dentro de `props` e pesa no
      # `weight_lb` acima.
      liquid_capacity_l: (liquid_capacity_l if liquid_capacity_l.positive?),
      # Bônus de CA do ESCUDO do catálogo (+2 no PHB, +3 no "Escudo Grande"). O
      # front somava +2 fixo; o leitor é o mesmo da conta do servidor.
      shield_ac_bonus: (ItemArmorPropsMapper.shield_bonus_from_item(item) if item&.shield?),
      # A ARMADURA do catálogo fora da tabela estática do front (05/12/2026: a da forja do ZaraGod, a do editor):
      # { cat:, base:, dex_cap:, stealth_dis:, str_req: }. Sem isto a CA dela caía em "10+DES (?)".
      armor_props: (ItemArmorPropsMapper.from_item(item) if item&.armor?),
      # Slots do CINTO (contagem, do catálogo). O ponteiro (`belt_sheet_item_id`)
      # também já viaja dentro de `props`.
      belt_slot_props: belt_slot_props,
      # Slots EXTERNOS da bolsa — mesma mecânica, sem vocação.
      bag_slot_count: (bag_slot_count if bag_slot_count.positive?),
      # Só viaja quando é `true`: a ausência já significa "não é foco", e gravar
      # `false` em toda linha do inventário só engorda o JSON.
      arcane_focus: (true if arcane_focus?),
      # Usos: quanto cabe (catálogo) e quanto resta (instância).
      uses_props: uses_props,
      uses_remaining: uses_remaining,
      notes: notes,
      position: position,
    }
  end

  # Usos declarados no CATÁLOGO (quantos cabem, e quando voltam).
  # Memoiza com `defined?`, não com `||=`: a resposta normal é NIL (a esmagadora
  # maioria dos itens não tem usos) e `||=` nunca guarda nil — cada chamada
  # refazia o `Item.find_by` do EquipmentRules. `as_inventory_json` chama três
  # vezes por linha, então na bolsa isso era N+1 puro.
  def uses_props
    return @uses_props if defined?(@uses_props)

    @uses_props = begin
      EquipmentRules.uses_props(self)
    rescue NameError
      nil
    end
  end

  def uses_max
    uses_props&.dig('uses_max')
  end

  def uses_recharge
    uses_props&.dig('uses_recharge')
  end

  # Quantos usos restam NESTA instância.
  #
  # Ausente = cheio. Um kit recém-comprado não precisa de gravação nenhuma para
  # estar cheio — só o gasto escreve.
  def uses_remaining
    max = uses_max
    return nil unless max

    bruto = (props_json || {})['uses_remaining']
    bruto.nil? ? max : bruto.to_i.clamp(0, max)
  end

  # Props do recipiente, vindas do CATÁLOGO (a instância não as tem).
  def ammunition_container_props
    @ammunition_container_props ||= begin
      EquipmentRules.ammunition_container_props(self)
    rescue NameError
      nil
    end
  end

  # `true` para recipiente de munição.
  #
  # Leitor TOLERANTE: aceita o recipiente DECLARADO no catálogo e também o
  # nome. A "Aljava" existe em fichas desde antes de recipiente ser um conceito;
  # exigir a declaração faria a munição de todas elas sair do lugar.
  def quiver?
    return true if ammunition_container_props.present?

    identity = normalized_inventory_identity
    identity.include?('aljava') || identity.include?('quiver')
  end

  # Esta linha é uma BOLSA? A declaração canônica é o catálogo
  # (`category: 'bag'` + `props.capacity_kg`); o nome cobre a bolsa avulsa que
  # o mestre criou à mão — o mesmo par de leitores do `quiver?`.
  def bag?
    return true if bag_capacity_kg.positive?

    identity = normalized_inventory_identity
    identity.include?('bolsa') || identity.include?('mochila') ||
      identity.include?('sacola') || identity.include?('backpack')
  end

  # Capacidade em KG, do CATÁLOGO (o banco é canônico em kg). 0 = sem teto
  # declarado — a bolsa manual do mestre guarda sem limite.
  #
  # ⚠️ ÍNDICE primeiro, associação como fallback — e não o contrário. O
  # `resolve_catalog_item` resolve por NOME e o ItemResolver CRIA um registro
  # novo quando o nome não casa: a bolsa renomeada ("Bolsa Pequena" sobre o
  # catálogo `bolsa-viagem`) ganha `item_id` de um CLONE sem capacidade, e a
  # associação-primeiro leria teto 0 (= sem limite) em silêncio. O `item_index`
  # é o identificador canônico que a linha aponta.
  def bag_capacity_kg
    @bag_capacity_kg ||= begin
      registro = (Item.find_by(api_index: item_index) if item_index.present? && defined?(Item))
      registro ||= item
      ((registro&.props || {})['capacity_kg']).to_f
    rescue StandardError
      0.0
    end
  end

  # ALGIBEIRA: recipiente de MOEDAS, contado em PEÇAS. PHB cap. 5: a algibeira
  # leva 6 lb, e 50 moedas pesam 1 lb — as 300 do catálogo. 0 = não guarda.
  #
  # ⚠️ SÓ pela capacidade declarada, nunca pelo nome: "bolsa PO ×120" é dinheiro
  # solto e a "Bolsa de componentes" é foco. Leitura índice-primeiro, como a da
  # bolsa — a linha renomeada não perde o teto.
  def coin_capacity
    @coin_capacity ||= begin
      registro = (Item.find_by(api_index: item_index) if item_index.present? && defined?(Item))
      registro ||= item
      ((registro&.props || {})['coin_capacity']).to_i
    rescue StandardError
      0
    end
  end

  def coin_container?
    coin_capacity.positive?
  end

  # Quantos LITROS o recipiente leva (catálogo, `liquid_capacity_l`) — o Barril
  # do livro leva 160. Leitura índice-primeiro, como a da algibeira.
  def liquid_capacity_l
    @liquid_capacity_l ||= begin
      registro = (Item.find_by(api_index: item_index) if item_index.present? && defined?(Item))
      registro ||= item
      ((registro&.props || {})['liquid_capacity_l']).to_f
    rescue StandardError
      0.0
    end
  end

  def liquid_container?
    liquid_capacity_l.positive?
  end

  # O conteúdo desta linha (`{ 'name', 'amount_l' }`), ou nil quando vazio.
  def liquid_contents
    h = (props_json || {})[LIQUID_PROP]
    h.is_a?(Hash) && h['amount_l'].to_f.positive? ? h : nil
  end

  # Guarda (litros > 0) ou tira (< 0) LÍQUIDO deste recipiente.
  #
  # Teto e saldo são do SERVIDOR: duas abas abertas não enchem o mesmo barril
  # duas vezes. ⚠️ Um líquido por recipiente — pôr Vinho num barril com Água é
  # recusado, senão a ficha diria "Vinho 160 L" de um barril quase todo de água.
  def transfer_liquid!(litros, name: nil)
    raise ArgumentError, "#{item_name} não guarda líquido" unless liquid_container?

    delta = litros.to_f.round(2)
    raise ArgumentError, 'Informe quantos litros' if delta.zero?

    with_lock do
      atual = liquid_contents
      tem = atual ? atual['amount_l'].to_f : 0.0
      nome_atual = atual && atual['name'].to_s.strip.presence
      nome_novo = name.to_s.strip.presence
      novo = (tem + delta).round(2)
      teto = liquid_capacity_l
      fmt = ->(v) { self.class.formatar_litros(v) }

      raise ArgumentError, "#{item_name} só tem #{fmt.(tem)} L" if novo.negative?
      raise ArgumentError, "#{item_name} comporta até #{fmt.(teto)} L (ficaria com #{fmt.(novo)})" if novo > teto
      if delta.positive? && nome_atual && nome_novo && !nome_novo.casecmp?(nome_atual)
        raise ArgumentError, "#{item_name} tem #{nome_atual}: esvazie antes de guardar #{nome_novo}"
      end

      props = (props_json || {}).dup
      if novo.zero?
        props.delete(LIQUID_PROP)
      else
        props[LIQUID_PROP] = { 'name' => nome_atual || nome_novo || 'Água', 'amount_l' => novo }
      end
      update!(props_json: props)
    end
    self
  end

  # 160.0 → "160"; 0.12 → "0,12" (litros como a mesa escreve).
  def self.formatar_litros(valor)
    format('%g', valor.to_f.round(2)).tr('.', ',')
  end

  # A BOLSA que o personagem traz às costas, se for uma bolsa que lá está.
  # O slot é um só; quem decide é a natureza do item.
  def self.worn_bag_for(sheet)
    sheet.sheet_items.find { |si| si.equipped? && si.slot.to_s == 'back' && si.bag? }
  end

  # ⚠️ CONSUMÍVEL para efeito de SACAR: pegar uma poção de um maço de cinco tira
  # UMA, e as outras quatro ficam guardadas. Uma espada não se divide.
  #
  # Lê o catálogo pelo `item_index` primeiro — a mesma leitura índice-primeiro
  # do resto do modelo, porque a linha renomeada não pode perder o `kind`.
  def consumable_like?
    registro = (Item.find_by(api_index: item_index) if item_index.present? && defined?(Item))
    registro ||= item
    registro&.kind.to_s == 'consumable'
  rescue StandardError
    false
  end

  # Bolsa (SheetItem id) onde esta linha está guardada; nil = solta.
  def stored_in_bag_id
    (props_json || {})[BAG_CONTAINER_PROP]
  end

  # CINTO com slots: recipiente de CONTAGEM, não de peso. O criador declara
  # quantos slots LIVRES (arma, ferramenta, aljava — coisas de sacar) e quantos
  # de CONSUMÍVEL o cinto oferece. Mesma leitura índice-primeiro da bolsa: a
  # linha renomeada não pode perder os slots do catálogo.
  def belt_slot_props
    return @belt_slot_props if defined?(@belt_slot_props)

    @belt_slot_props = begin
      registro = (Item.find_by(api_index: item_index) if item_index.present? && defined?(Item))
      registro ||= item
      props = registro&.props || {}
      livres = props['belt_free_slots'].to_i
      consumiveis = props['belt_consumable_slots'].to_i
      (livres.positive? || consumiveis.positive?) ? { 'free' => livres, 'consumable' => consumiveis } : nil
    rescue StandardError
      nil
    end
  end

  def belt?
    belt_slot_props.present?
  end

  # Cinto (SheetItem id) onde esta linha está presa; nil = fora de cinto.
  def stored_on_belt_id
    (props_json || {})[BELT_CONTAINER_PROP]
  end

  # Vaga de CONSUMÍVEL — slot do cinto ou bolso de fora da bolsa — leva UMA
  # unidade: os serviços dividem a pilha ao prender. Mas o −/+ do detalhe
  # AUMENTAVA a linha já presa, e duas poções iam para uma vaga só (a mesa viu
  # "×2" no cinto em 29/09; o bolso ganhou a mesma regra em 30/09). Só barra
  # SUBIR: beber é diminuir, e a pilha antiga (de antes da divisão) tem de
  # poder esvaziar.
  def consumivel_em_vaga_um_por_vez
    return if stored_on_belt_id.blank? && stored_on_bag_slot_id.blank?
    return unless quantity.to_i > 1 && quantity.to_i > quantity_was.to_i
    return unless SheetItems::StowOnBeltService.slot_kind_for(self) == 'consumable'

    errors.add(:base, 'Em cinto e bolso é uma poção por slot — some a pilha dentro da bolsa.')
  end

  # Slots EXTERNOS da bolsa: quantos bolsos de fora ela tem. Mesma mecânica de
  # contagem do cinto, mas SEM vocação — o bolso de fora leva o que couber, e
  # é isso que o distingue. Leitura índice-primeiro, como a capacidade.
  def bag_slot_count
    return @bag_slot_count if defined?(@bag_slot_count)

    @bag_slot_count = begin
      registro = (Item.find_by(api_index: item_index) if item_index.present? && defined?(Item))
      registro ||= item
      ((registro&.props || {})['bag_slots']).to_i
    rescue StandardError
      0
    end
  end

  def bag_with_slots?
    bag_slot_count.positive?
  end

  # FOCO DE CONJURAÇÃO declarado pelo mestre. Capacidade, NÃO casa: a armadura
  # marcada continua vestida no torso — quem decide slot é o front, e lá o foco
  # é a última pergunta, não a primeira.
  #
  # Catálogo primeiro, linha depois: o mestre marca no editor do item, mas a
  # linha feita à mão (sem entrada no catálogo) também pode declarar a sua.
  def arcane_focus?
    return @arcane_focus if defined?(@arcane_focus)

    @arcane_focus = begin
      registro = (Item.find_by(api_index: item_index) if item_index.present? && defined?(Item))
      registro ||= item
      declarado = (registro&.props || {})['arcane_focus']
      # ITEM MÁGICO vive noutra tabela: o editor grava em `MagicItem.properties`
      # e NÃO há espelho vivo para `items.props` — só o rake de importação o
      # refaz. Sem esta consulta o mestre marcava a caixa e a ficha nunca via.
      declarado = magic_item_arcane_focus if declarado.nil?
      declarado = (props_json || {})['arcane_focus'] if declarado.nil?
      declarado.present? && declarado.to_s != 'false'
    rescue StandardError
      false
    end
  end

  # A flag no gêmeo `MagicItem`, casado pelo slug (= `item_index` da linha).
  def magic_item_arcane_focus
    return nil unless item_index.present? && defined?(MagicItem)

    (MagicItem.find_by(slug: item_index)&.properties || {})['arcane_focus']
  rescue StandardError
    nil
  end

  # Bolsa (SheetItem id) em cujo slot EXTERNO esta linha está presa.
  def stored_on_bag_slot_id
    (props_json || {})[BAG_SLOT_CONTAINER_PROP]
  end

  # Peso em KG de uma linha inteira (unitário × quantidade). Canônico do banco.
  def self.stack_weight_kg(linha, quantity: nil)
    unitario = EquipmentRules.item_weight_kg(linha).to_f
    unitario * (quantity || linha.quantity || 1).to_i
  rescue StandardError
    0.0
  end

  # Peso já guardado NESTA bolsa. `except` tira uma linha da soma — quem vai
  # entrar não pode contar duas vezes se já estava lá.
  def bag_load_kg(except: nil)
    escopo = sheet.sheet_items
                  .where("props_json ->> '#{BAG_CONTAINER_PROP}' = ?", id.to_s)
    escopo = escopo.where.not(id: except.id) if except
    escopo.sum { |si| SheetItem.stack_weight_kg(si) }
  end

  # Cabe? Teto 0 = bolsa sem capacidade declarada: sem limite.
  #
  # A tolerância é a mesma do front (`bagCapacity.ts`) para os dois
  # concordarem na borda — a autoridade é aqui, com as linhas travadas.
  def bag_room_for?(candidato, quantity: nil)
    teto = bag_capacity_kg
    return true if teto <= 0

    novo = bag_load_kg(except: candidato) + SheetItem.stack_weight_kg(candidato, quantity: quantity)
    novo <= teto + 0.0001
  end

  # O que este recipiente aceita. Vazio = aceita qualquer munição (é o caso da
  # aljava legada, que não declara nada).
  def accepted_ammunition_indexes
    Array(ammunition_container_props&.dig('ammunition_types'))
  end

  # FAMÍLIA de munição (flecha, virote, bala, agulha) — a chave canônica que a
  # aljava compara, e não o índice inteiro do item.
  #
  # ⚠️ O bug que isto conserta: a aljava declara `["flecha", "virote"]` e a
  # comparação era `aceitos.include?(item_index)`. Uma munição MÁGICA
  # ("flecha-de-fogo", "virote-de-gelo", "agulhas-de-zarabatana") nunca casava
  # o índice inteiro e era recusada por TODA aljava do banco — as três do
  # catálogo estavam inutilizáveis.
  #
  # Ordem: a família DECLARADA (`sub_category` do item mágico: arrow/bolt/
  # needle) vence; sem ela, o nome/índice é o leitor tolerante do legado.
  AMMO_FAMILY_SYNONYMS = {
    'flecha' => %w[flecha flechas arrow arrows seta setas],
    'virote' => %w[virote virotes bolt bolts crossbow-bolt crossbow-bolts quarrel],
    'bala'   => %w[bala balas pedra pedras sling-bullet bullet],
    'agulha' => %w[agulha agulhas needle needles blowgun-needle],
  }.freeze

  def self.ammunition_family(raw)
    texto = ActiveSupport::Inflector.transliterate(raw.to_s).downcase
    AMMO_FAMILY_SYNONYMS.each do |familia, sinonimos|
      return familia if sinonimos.any? { |s| texto.match?(/(?:^|[- ])#{Regexp.escape(s)}(?:$|[- ])/) }
    end
    nil
  end

  # A família DESTA pilha de munição.
  def ammunition_family
    declarada = magic_twin_sub_category.presence || item&.sub_category.presence
    familia = self.class.ammunition_family(declarada) if declarada.present?
    familia || self.class.ammunition_family(item_index) || self.class.ammunition_family(item_name)
  end

  # `sub_category` do item mágico gêmeo (mesmo slug) — é lá que a munição
  # mágica declara ser flecha/virote/agulha.
  def magic_twin_sub_category
    return nil if item_index.blank?
    return nil unless defined?(MagicItem)

    MagicItem.find_by(slug: item_index)&.sub_category
  rescue StandardError
    nil
  end

  # Quantas peças cabem. `nil` = sem limite declarado.
  def ammunition_capacity
    ammunition_container_props&.dig('ammunition_capacity')
  end

  # Quanto já está guardado aqui — soma das pilhas que apontam para este id.
  def ammunition_stored_count
    sheet.sheet_items
      .where("props_json ->> '#{AMMUNITION_CONTAINER_PROP}' = ?", id.to_s)
      .sum(:quantity)
  end

  # `true` para uma pilha de munição.
  #
  # O CATÁLOGO manda: `kind: ammunition` cobre pedra de funda e agulha de
  # zarabatana, que a regex por nome não conhecia — elas existiam no catálogo
  # como munição e mesmo assim não podiam entrar num recipiente. O nome
  # continua valendo para item solto, sem catálogo por trás.
  # É uma pilha de MUNIÇÃO?
  #
  # ⚠️ DECLARAÇÃO primeiro. A regex de nome conhecia só flecha e virote — a
  # "Agulhas de Zarabatana" (munição mágica com `category: ammunition`
  # declarada) não era sequer reconhecida como munição, e o erro que o jogador
  # via era "o item selecionado não é uma pilha de munição". Bala de funda
  # tinha o mesmo destino.
  def ammunition?
    return true if item&.kind.to_s == 'ammunition'
    return true if magic_twin_category.to_s == 'ammunition'

    # Leitor tolerante do legado: agora cobre as QUATRO famílias, não duas.
    self.class.ammunition_family(item_index).present? ||
      self.class.ammunition_family(item_name).present?
  end

  # `category` do item mágico gêmeo — onde a munição mágica se declara.
  def magic_twin_category
    return nil if item_index.blank?
    return nil unless defined?(MagicItem)

    MagicItem.find_by(slug: item_index)&.category
  rescue StandardError
    nil
  end

  def ammunition_container_id
    value = (props_json || {})[AMMUNITION_CONTAINER_PROP]
    value.present? ? value.to_s : nil
  end

  private

  def normalized_inventory_identity
    [item_index, item_name]
      .compact
      .join(' ')
      .unicode_normalize(:nfd)
      .gsub(/\p{Mn}/, '')
      .downcase
      .gsub(/[^a-z0-9]+/, '-')
  end

  def release_ammunition_contents
    sheet.sheet_items
         .where("props_json ->> 'quiver_sheet_item_id' = ?", id.to_s)
         .find_each do |ammunition|
      props = (ammunition.props_json || {}).deep_dup.stringify_keys
      props.delete(AMMUNITION_CONTAINER_PROP)
      ammunition.update!(props_json: props)
    end
  end

  # Apagar a bolsa não pode APAGAR o que está dentro: o conteúdo volta solto
  # para a mochila (mesma regra da aljava).
  def release_bag_contents
    self.class.where(sheet_id: sheet_id)
        .where("props_json ->> '#{BAG_CONTAINER_PROP}' = ?", id.to_s)
        .find_each do |guardado|
      props = (guardado.props_json || {}).deep_dup.stringify_keys
      props.delete(BAG_CONTAINER_PROP)
      guardado.update!(props_json: props)
    end
  end

  # Apagar a bolsa solta o que estava nos bolsos de FORA — mesma regra do que
  # estava dentro (`release_bag_contents`) e do cinto.
  def release_bag_slot_contents
    self.class.where(sheet_id: sheet_id)
        .where("props_json ->> '#{BAG_SLOT_CONTAINER_PROP}' = ?", id.to_s)
        .find_each do |preso|
      props = (preso.props_json || {}).deep_dup.stringify_keys
      props.delete(BAG_SLOT_CONTAINER_PROP)
      preso.update!(props_json: props)
    end
  end

  # Apagar o cinto solta o que estava preso nele — mesma regra da bolsa.
  def release_belt_contents
    self.class.where(sheet_id: sheet_id)
        .where("props_json ->> '#{BELT_CONTAINER_PROP}' = ?", id.to_s)
        .find_each do |preso|
      props = (preso.props_json || {}).deep_dup.stringify_keys
      props.delete(BELT_CONTAINER_PROP)
      preso.update!(props_json: props)
    end
  end

  # Apagar a ALGIBEIRA não apaga o dinheiro: as moedas voltam para a Carteira.
  #
  # ⚠️ Sem `if: :coin_container?`, de propósito: o mestre pode tirar a
  # capacidade do catálogo com moedas lá dentro, e a algibeira da lista ficaria
  # órfã com o dinheiro. Item sem algibeira ligada não grava nada.
  # A ficha inteira a ser apagada não tem para onde devolver — e gravá-la a
  # meio da própria remoção só arriscaria abortar a remoção.
  def release_coin_pouch
    return if destroyed_by_association

    sheet&.release_item_coin_pouch!(id)
  end

  # Garante que todo SheetItem aponte para um Item canonico no catalogo.
  # Se o caller (controller, service, importer) ja passou item_id, respeita.
  # Caso contrario, resolve via ItemResolver — que tenta achar Item existente
  # por nome/slug ou cria um novo a partir das tabelas EquipmentRules. O
  # `item_index` tambem e populado para manter consistencia com o frontend
  # (mapApiInventoryItem usa `index` como chave estavel pra weapons).
  def resolve_catalog_item
    return if item_id.present?
    return if item_name.blank?

    resolver = ItemResolver.new
    item = resolver.resolve(name: item_name, category: category)
    return unless item

    self.item_id = item.id
    self.item_index = item.api_index if item_index.blank?
  rescue StandardError => e
    Rails.logger.warn("SheetItem#resolve_catalog_item failed: #{e.class}: #{e.message}")
  end

  def sanitize_slot
    unless equipped
      self.slot = nil
    end
  end

  # Slot legado → canônico, ANTES da validação (senão o cliente antigo levaria
  # 422 no lugar de funcionar). `circlet` → `helmet` desde 29/08.
  def canonicalize_legacy_slot
    self.slot = self.class.canonicalize_slot(slot) if slot.present?
  end

  def validate_equipment_proficiency
    return unless equipped
    # armor/shield checks
    if slot.to_s == 'shield'
      cats = EquipmentRules.allowed_armor_categories(sheet)
      unless cats.include?('shields')
        errors.add(:base, 'Sem proficiência em escudos')
      end
    end
    if slot.to_s == 'armor' || armor_like?
      res = EquipmentRules.can_wear?(sheet: sheet, armor_item: self)
      errors.add(:base, (res[:reason] || 'Sem proficiência em armadura')) unless res[:ok]
    end

    # off-hand: arma deve ser leve (regra básica de duas armas)
    if slot.to_s == 'off_hand'
      begin
        if EquipmentRules.is_weapon?(self)
          props = EquipmentRules.weapon_props(self) || {}
          is_light = !!props[:light]
          # permitir não-leve se explicitamente habilitado nos props_json (porta de entrada para façanhas/estilos)
          allow_override = !!(props_json || {})['allow_offhand_non_light']
          # ou se o personagem possuir façanha "Dual Wielder"/"Empunhador Duplo"
          allow_override ||= has_dual_wielder_feat?
          unless is_light || allow_override
            errors.add(:base, 'A arma da mão secundária deve ser leve')
          end
        end
      rescue NameError
        # sem EquipmentRules, não valida
      end
    end
  rescue NameError
    # EquipmentRules não disponível: não valida
  end

  def armor_like?
    key = (item_index || item_name || '').to_s.downcase
    idx = key.strip.gsub(' ', '-').gsub(/ç/,'c').gsub(/á|à|ã|â/,'a').gsub(/é|ê/,'e').gsub(/í/,'i').gsub(/ó|ô|õ/,'o').gsub(/ú/,'u')
    EquipmentRules::ARMOR_TABLE.key?(idx) rescue false
  end

  # Match por:
  #   1) `api_index` canônico (`mestre_de_armas_duplas` no DB; `dual_wielder` em
  #      payloads vindos do front/SRD).
  #   2) substring do nome (PT-BR oficial + variantes históricas).
  # Bug histórico: a checagem só por substring `'duas armas'` não cobria
  # o nome canônico `'Mestre de Armas Duplas'` — usuário com a façanha
  # ficava bloqueado de equipar arma não-leve na mão secundária.
  DUAL_WIELDER_NAME_PATTERNS = [
    'mestre de armas duplas',  # PT-BR oficial (config/feats_improved.yml)
    'dual wielder',            # SRD EN
    'empunhador duplo',        # tradução alternativa
    'duas armas',              # match histórico
    'duelista duplo',          # tradução alternativa
  ].freeze
  DUAL_WIELDER_API_INDEXES = %w[mestre_de_armas_duplas dual_wielder].freeze

  def has_dual_wielder_feat?
    begin
      api_indexes = []
      names = []
      begin
        Array(sheet.feats).each do |f|
          api_indexes << f.api_index.to_s.downcase if f.respond_to?(:api_index) && f.api_index.present?
          names << f.name.to_s.downcase if f.respond_to?(:name) && f.name.present?
        end
      rescue; end
      begin
        feats_meta = Array((sheet.metadata || {})['feats'])
        feats_meta.each do |f|
          api_indexes << (f['api_index'] || f[:api_index]).to_s.downcase
          names << (f['name'] || f[:name]).to_s.downcase
        end
      rescue; end
      api_indexes.compact.any? { |idx| DUAL_WIELDER_API_INDEXES.include?(idx) } ||
        names.compact.any? { |n| DUAL_WIELDER_NAME_PATTERNS.any? { |pat| n.include?(pat) } }
    rescue
      false
    end
  end

  # As casas das MÃOS (o que se segura).
  SLOTS_DAS_MAOS = %w[main_hand off_hand shield].freeze

  # MEMBRO PERDIDO (05/10, Guia do Mestre — Ferimentos Persistentes): sem uma das mãos (ou com o gancho, a lâmina no
  # lugar dela) o personagem não segura nada com as duas mãos e segura UM objeto por vez; sem as duas, nada. Ver
  # `Sheets::Membros`. O "um por vez" é troca, não erro (como o escudo tira a mão secundária): ver
  # `enforce_slot_exclusivity_and_conflicts`.
  def cabe_nas_maos_que_sobram
    return unless equipped && SLOTS_DAS_MAOS.include?(slot.to_s)
    # só ao EQUIPAR (ou trocar a empunhadura): gastar a adaga arremessada que já estava na mão não é equipar de novo
    return unless will_save_change_to_equipped? || will_save_change_to_slot? || muda_a_empunhadura?

    livres = maos_livres_da_ficha
    return if livres >= 2

    if livres <= 0
      errors.add(:base, 'Sem mãos para segurar (membro perdido)')
    elsif segura_com_duas_maos?
      errors.add(:base, 'Com uma mão só, nada de duas mãos (membro perdido)')
    end
  end

  def muda_a_empunhadura?
    will_save_change_to_props_json? &&
      (attribute_in_database(:props_json) || {})['using_two_hands'].present? != (props_json || {})['using_two_hands'].present?
  end

  def maos_livres_da_ficha
    sheet ? Sheets::Membros.maos_livres(Sheets::Membros.da_ficha(sheet)) : 2
  rescue StandardError
    2
  end

  # Este item, na mão, ocupa as DUAS? A arma de duas mãos, a versátil empunhada com as duas e o item comum que quem
  # equipou declarou segurar com as duas.
  def segura_com_duas_maos?
    using_two = (props_json || {})['using_two_hands'] ? true : false
    if EquipmentRules.is_weapon?(self)
      props = EquipmentRules.weapon_props(self) || {}
      (props[:hands].to_i == 2) || (props[:versatile] && using_two) || false
    else
      using_two
    end
  rescue NameError
    using_two
  end

  public :segura_com_duas_maos?

  # Garante que apenas um item ocupe cada slot por ficha e resolve conflitos simples
  def enforce_slot_exclusivity_and_conflicts
    return unless equipped && slot.present?
    # Desmarca outros itens no mesmo slot para esta ficha
    SheetItem.where(sheet_id: sheet_id).where.not(id: id).where(slot: slot).update_all(equipped: false, slot: nil)

    # Uma mão só (membro perdido): o que estava na outra casa das mãos sai — um objeto por vez
    if SLOTS_DAS_MAOS.include?(slot.to_s) && maos_livres_da_ficha == 1
      SheetItem.where(sheet_id: sheet_id, equipped: true, slot: SLOTS_DAS_MAOS).where.not(id: id).update_all(equipped: false, slot: nil)
    end

    # Regras de conflito básicas entre slots
    begin
      # Se equipou escudo, desocupa mão secundária
      if slot.to_s == 'shield'
        SheetItem.where(sheet_id: sheet_id, equipped: true, slot: 'off_hand').update_all(equipped: false, slot: nil)
      end

      # Se equipou em off_hand, remove escudo
      if slot.to_s == 'off_hand'
        SheetItem.where(sheet_id: sheet_id, equipped: true, slot: 'shield').update_all(equipped: false, slot: nil)
      end

      # Duas mãos na principal → não sobra mão para off_hand nem escudo.
      #
      # ⚠️ A condição NÃO é mais "é arma". Segurar é capacidade de qualquer
      # item: o mestre pode mandar carregar um baú, um corpo ou um totem com as
      # duas mãos, e a mão secundária tem de cair na mesma. Com o gate em
      # `is_weapon?`, `using_two_hands: true` num item comum era gravado e
      # ignorado — o personagem ficava a segurar um baú e um escudo.
      if slot.to_s == 'main_hand'
        using_two = (props_json || {})['using_two_hands'] ? true : false
        is_two_handed =
          if EquipmentRules.is_weapon?(self)
            props = EquipmentRules.weapon_props(self) || {}
            (props[:hands].to_i == 2) || (props[:versatile] && using_two)
          else
            # Item comum: quem manda é a declaração de quem equipou.
            using_two
          end
        if is_two_handed
          SheetItem.where(sheet_id: sheet_id, equipped: true, slot: ['off_hand','shield']).update_all(equipped: false, slot: nil)
        end
      end
    rescue NameError
      # EquipmentRules não disponível
    end
  end
end
