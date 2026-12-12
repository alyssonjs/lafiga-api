class EquipmentRules
  # Convencao do PHB pt-BR: a traducao converteu 1 lb = 0,5 kg (espada longa
  # 3 lb = 1,5 kg; acido 1 lb = 0,5 kg; mochila 5 lb = 2,5 kg). O fator NAO e
  # o fisico 2.20462: com ele os numeros do livro nunca batem (1,5 kg viraria
  # 3,31 lb). A economia de regras do jogo (capacidade de carga, carroca) e em
  # lb — esta e a UNICA fronteira onde kg vira lb.
  #
  # No CORPO da classe e nao dentro do `class << self`: vivia no singleton, e
  # por isso `EquipmentRules::LB_PER_KG` nao resolvia de fora. Quem precisava
  # da conversao escrevia o literal — foi assim que o servico de perfil ficou
  # com o fator fisico e divergiu da tela por 9%.
  LB_PER_KG = 2.0

  # Materiais da troca de paleta do personagem LPC do mapa (02/10). No CORPO da classe pelo mesmo motivo do
  # LB_PER_KG: no singleton, `EquipmentRules::LPC_MATERIAIS` não resolveria de fora.
  LPC_MATERIAIS = %w[body hair cloth metal eye wood].freeze
  # as cores que o jogador pinta no EXEMPLAR (`sanitize_lpc_cores`): o corpo, o cabelo e o olho são do personagem
  LPC_MATERIAIS_DO_EXEMPLAR = %w[cloth metal wood].freeze
  # As casas que vestem um MODELO de armadura (o peitoral, as peças por parte e o escudo) — onde a armadura mágica
  # busca o modelo da armadura-base (`lpc_pecas_do_magico`).
  CASAS_COM_MODELO_LPC = %w[armor shield armor_head armor_shoulders armor_arms armor_hands armor_legs armor_feet].freeze

  # Conversão de moedas -> sempre guardar em cp (cobre) para contas
  CURRENCY = {
    'pc' => 1,     # cobre
    'pp' => 10,    # prata
    'po' => 100,   # ouro
    'pl' => 1000,  # platina (se aparecer)
  }.freeze

  # ===== ARSENAL =====
  # @deprecated_request_time_source Em runtime, preferir `Item` + `props`
  # (ver `ItemWeaponPropsMapper` / `EquipmentRules.weapon_props`). Esta tabela
  # permanece só como fallback até cobertura DB = 100% e remoção planejada.
  # Adicionados: cost_cp (inteiro, em cp) e weight_kg (Float, em kg)
  WEAPON_TABLE = {
    # Simples Corpo-a-Corpo
    'club'              => { type: 'melee',  hands: 1, light: true,                           category: 'simple',  damage_die: '1d4', cost_cp: 10,  weight_kg: 1.0  }, # Porrete 1 pp, ~1 kg
    'clava'             => { type: 'melee',  hands: 1, light: true,                           category: 'simple',  damage_die: '1d4', cost_cp: 10,  weight_kg: 1.0  },
    'dagger'            => { type: 'melee',  hands: 1, light: true, finesse: true, thrown: true, range: '20/60', category: 'simple', damage_die: '1d4', cost_cp: 200, weight_kg: 0.5 },
    'adaga'             => { type: 'melee',  hands: 1, light: true, finesse: true, thrown: true, range: '20/60', category: 'simple', damage_die: '1d4', cost_cp: 200, weight_kg: 0.5 },
    'greatclub'         => { type: 'melee',  hands: 2,                                         category: 'simple',  damage_die: '1d8', cost_cp: 20,  weight_kg: 5.0  }, # Clava grande 2 pp, 5 kg
    'mace'              => { type: 'melee',  hands: 1,                                         category: 'simple',  damage_die: '1d6', cost_cp: 500, weight_kg: 2.0  }, # Maça 5 po? (texto mostra 2 po/5 po em blocos distintos; manter 5 po = 500 cp é o padrão)
    'maça'              => { type: 'melee',  hands: 1,                                         category: 'simple',  damage_die: '1d6', cost_cp: 500, weight_kg: 2.0  },
    'sickle'            => { type: 'melee',  hands: 1, light: true,                            category: 'simple',  damage_die: '1d4', cost_cp: 100, weight_kg: 1.0  }, # Foice curta 1 po, 1 kg
    'foice'             => { type: 'melee',  hands: 1, light: true,                            category: 'simple',  damage_die: '1d4', cost_cp: 100, weight_kg: 1.0  },
    'spear'             => { type: 'melee',  hands: 1, versatile: true, thrown: true, range: '20/60', category: 'simple', damage_die: '1d6', versatile_die: '1d8', cost_cp: 100, weight_kg: 1.5 },
    'lança'             => { type: 'melee',  hands: 1, versatile: true, thrown: true, range: '20/60', category: 'simple', damage_die: '1d6', versatile_die: '1d8', cost_cp: 100, weight_kg: 1.5 },
    'quarterstaff'      => { type: 'melee',  hands: 1, versatile: true,                        category: 'simple',  damage_die: '1d6', versatile_die: '1d8', cost_cp: 20,  weight_kg: 2.0  }, # Bordão 2 pp, 2 kg
    'cajado'            => { type: 'melee',  hands: 1, versatile: true,                        category: 'simple',  damage_die: '1d6', versatile_die: '1d8', cost_cp: 20,  weight_kg: 2.0  },
    'handaxe'           => { type: 'melee',  hands: 1, light: true, thrown: true, range: '20/60', category: 'simple', damage_die: '1d6', cost_cp: 500, weight_kg: 1.0 }, # Machadinha 5 po, 1 kg
    'machadinha'        => { type: 'melee',  hands: 1, light: true, thrown: true, range: '20/60', category: 'simple', damage_die: '1d6', cost_cp: 500, weight_kg: 1.0 },
    'javelin'           => { type: 'melee',  hands: 1, thrown: true, range: '30/120',          category: 'simple',  damage_die: '1d6', cost_cp: 50,  weight_kg: 1.0  }, # Azagaia 5 pp, 1 kg
    'azagaia'           => { type: 'melee',  hands: 1, thrown: true, range: '30/120',          category: 'simple',  damage_die: '1d6', cost_cp: 50,  weight_kg: 1.0  },
    'light-hammer'      => { type: 'melee',  hands: 1, light: true, thrown: true, range: '20/60', category: 'simple', damage_die: '1d4', cost_cp: 200, weight_kg: 1.0 }, # Martelo leve 2 po? (tabela “1 po 5 po 2 po” – adotar 2 po padrão SRD)
    'martelo-leve'      => { type: 'melee',  hands: 1, light: true, thrown: true, range: '20/60', category: 'simple', damage_die: '1d4', cost_cp: 200, weight_kg: 1.0 },

    # Simples à Distância
    'light-crossbow'    => { type: 'ranged', hands: 2,                                          category: 'simple',  damage_die: '1d8', range: '80/320', loading: true, cost_cp: 2500, weight_kg: 2.5 }, # Besta leve 25 po, 2,5 kg
    'besta-leve'        => { type: 'ranged', hands: 2,                                          category: 'simple',  damage_die: '1d8', range: '80/320', loading: true, cost_cp: 2500, weight_kg: 2.5 },
    'dart'              => { type: 'ranged', hands: 1, finesse: true,                           category: 'simple',  damage_die: '1d4', range: '20/60', cost_cp: 5,    weight_kg: 0.1 }, # Dardo 5 pc, 0,1 kg
    'dardo'             => { type: 'ranged', hands: 1, finesse: true,                           category: 'simple',  damage_die: '1d4', range: '20/60', cost_cp: 5,    weight_kg: 0.1 },
    'shortbow'          => { type: 'ranged', hands: 2,                                          category: 'simple',  damage_die: '1d6', range: '80/320', cost_cp: 2500, weight_kg: 1.0 }, # Arco curto 25 po, 1 kg
    'arco-curto'        => { type: 'ranged', hands: 2,                                          category: 'simple',  damage_die: '1d6', range: '80/320', cost_cp: 2500, weight_kg: 1.0 },
    'sling'             => { type: 'ranged', hands: 1,                                          category: 'simple',  damage_die: '1d4', range: '30/120', cost_cp: 10,   weight_kg: 0.0 }, # Funda 1 pp, peso n/a
    'funda'             => { type: 'ranged', hands: 1,                                          category: 'simple',  damage_die: '1d4', range: '30/120', cost_cp: 10,   weight_kg: 0.0 },

    # Marciais Corpo-a-Corpo
    'battleaxe'         => { type: 'melee',  hands: 1, versatile: true,                         category: 'martial', damage_die: '1d8', versatile_die: '1d10', cost_cp: 1000, weight_kg: 2.0 }, # 10 po, 2 kg
    'machado-de-batalha'=> { type: 'melee',  hands: 1, versatile: true,                         category: 'martial', damage_die: '1d8', versatile_die: '1d10', cost_cp: 1000, weight_kg: 2.0 },
    'flail'             => { type: 'melee',  hands: 1,                                          category: 'martial', damage_die: '1d8', cost_cp: 1000, weight_kg: 1.0 }, # 10 po, 1 kg
    'glaive'            => { type: 'melee',  hands: 2,                                          category: 'martial', damage_die: '1d10', reach: true, heavy: true, cost_cp: 2000, weight_kg: 3.0 },
    'halberd'           => { type: 'melee',  hands: 2,                                          category: 'martial', damage_die: '1d10', reach: true, heavy: true, cost_cp: 2000, weight_kg: 3.0 },
    'alabarda'          => { type: 'melee',  hands: 2,                                          category: 'martial', damage_die: '1d10', reach: true, heavy: true, cost_cp: 2000, weight_kg: 3.0 },
    'greataxe'          => { type: 'melee',  hands: 2,                                          category: 'martial', damage_die: '1d12', heavy: true, cost_cp: 3000, weight_kg: 3.5 },
    'machado-grande'    => { type: 'melee',  hands: 2,                                          category: 'martial', damage_die: '1d12', heavy: true, cost_cp: 3000, weight_kg: 3.5 },
    'greatsword'        => { type: 'melee',  hands: 2,                                          category: 'martial', damage_die: '2d6',  heavy: true, cost_cp: 5000, weight_kg: 3.0 },
    'montante'          => { type: 'melee',  hands: 2,                                          category: 'martial', damage_die: '2d6',  heavy: true, cost_cp: 5000, weight_kg: 3.0 },
    'maul'              => { type: 'melee',  hands: 2,                                          category: 'martial', damage_die: '2d6',  heavy: true, cost_cp: 1000, weight_kg: 5.0 },
    'lance'             => { type: 'melee',  hands: 1,                                          category: 'martial', damage_die: '1d12', reach: true, special: true, cost_cp: 1000, weight_kg: 2.5 }, # Lança de montaria
    'lanca-de-cavalaria'=> { type: 'melee',  hands: 1,                                          category: 'martial', damage_die: '1d12', reach: true, special: true, cost_cp: 1000, weight_kg: 2.5 },
    'longsword'         => { type: 'melee',  hands: 1, versatile: true,                         category: 'martial', damage_die: '1d8', versatile_die: '1d10', cost_cp: 1500, weight_kg: 1.5 },
    'espada-longa'      => { type: 'melee',  hands: 1, versatile: true,                         category: 'martial', damage_die: '1d8', versatile_die: '1d10', cost_cp: 1500, weight_kg: 1.5 },
    'morningstar'       => { type: 'melee',  hands: 1,                                          category: 'martial', damage_die: '1d8',  cost_cp: 1500, weight_kg: 2.0 }, # Maça estrela
    'maça-estrela'      => { type: 'melee',  hands: 1,                                          category: 'martial', damage_die: '1d8',  cost_cp: 1500, weight_kg: 2.0 },
    'pike'              => { type: 'melee',  hands: 2, reach: true, heavy: true,                category: 'martial', damage_die: '1d10', cost_cp: 500,  weight_kg: 3.0 }, # Pique 5 po? (texto mistura; manter 5 po padrão SRD=500 cp)
    'pique'             => { type: 'melee',  hands: 2, reach: true, heavy: true,                category: 'martial', damage_die: '1d10', cost_cp: 500,  weight_kg: 3.0 },
    'rapier'            => { type: 'melee',  hands: 1, finesse: true,                           category: 'martial', damage_die: '1d8',  cost_cp: 2500, weight_kg: 1.0 },
    'scimitar'          => { type: 'melee',  hands: 1, light: true, finesse: true,              category: 'martial', damage_die: '1d6',  cost_cp: 2500, weight_kg: 1.5 },
    'escimitarra'       => { type: 'melee',  hands: 1, light: true, finesse: true,              category: 'martial', damage_die: '1d6',  cost_cp: 2500, weight_kg: 1.5 },
    'shortsword'        => { type: 'melee',  hands: 1, light: true, finesse: true,              category: 'martial', damage_die: '1d6',  cost_cp: 1000, weight_kg: 1.0 },
    'espada-curta'      => { type: 'melee',  hands: 1, light: true, finesse: true,              category: 'martial', damage_die: '1d6',  cost_cp: 1000, weight_kg: 1.0 },
    'trident'           => { type: 'melee',  hands: 1, versatile: true, thrown: true, range: '20/60', category: 'martial', damage_die: '1d6', versatile_die: '1d8', cost_cp: 500, weight_kg: 2.0 },
    'tridente'          => { type: 'melee',  hands: 1, versatile: true, thrown: true, range: '20/60', category: 'martial', damage_die: '1d6', versatile_die: '1d8', cost_cp: 500, weight_kg: 2.0 },
    'war-pick'          => { type: 'melee',  hands: 1,                                          category: 'martial', damage_die: '1d8',  cost_cp: 500,  weight_kg: 1.0 },
    'picareta-de-guerra'=> { type: 'melee',  hands: 1,                                          category: 'martial', damage_die: '1d8',  cost_cp: 500,  weight_kg: 1.0 },
    'warhammer'         => { type: 'melee',  hands: 1, versatile: true,                         category: 'martial', damage_die: '1d8',  versatile_die: '1d10', cost_cp: 1500, weight_kg: 1.0 },
    'martelo-de-guerra' => { type: 'melee',  hands: 1, versatile: true,                         category: 'martial', damage_die: '1d8',  versatile_die: '1d10', cost_cp: 1500, weight_kg: 1.0 },
    'whip'              => { type: 'melee',  hands: 1, finesse: true, reach: true,              category: 'martial', damage_die: '1d4',  cost_cp: 200,  weight_kg: 1.0 },
    'chicote'           => { type: 'melee',  hands: 1, finesse: true, reach: true,              category: 'martial', damage_die: '1d4',  cost_cp: 200,  weight_kg: 1.0 },

    # Marciais à Distância
    'blowgun'           => { type: 'ranged', hands: 1,                                          category: 'martial', damage_die: '1',    range: '25/100', loading: true, cost_cp: 1000, weight_kg: 0.5 }, # Zarabatana 10 po, 0,5 kg
    'zarabatana'        => { type: 'ranged', hands: 1,                                          category: 'martial', damage_die: '1',    range: '25/100', loading: true, cost_cp: 1000, weight_kg: 0.5 },
    'hand-crossbow'     => { type: 'ranged', hands: 1, loading: true, light: true,              category: 'martial', damage_die: '1d6',  range: '30/120', cost_cp: 7500, weight_kg: 1.5 }, # Besta de mão 75 po, 1,5 kg
    'besta-de-mao'      => { type: 'ranged', hands: 1, loading: true, light: true,              category: 'martial', damage_die: '1d6',  range: '30/120', cost_cp: 7500, weight_kg: 1.5 },
    'heavy-crossbow'    => { type: 'ranged', hands: 2, loading: true, heavy: true,              category: 'martial', damage_die: '1d10', range: '100/400', cost_cp: 5000, weight_kg: 4.5 }, # Besta pesada 50 po, 4,5 kg
    'besta-pesada'      => { type: 'ranged', hands: 2, loading: true, heavy: true,              category: 'martial', damage_die: '1d10', range: '100/400', cost_cp: 5000, weight_kg: 4.5 },
    'longbow'           => { type: 'ranged', hands: 2, heavy: true,                             category: 'martial', damage_die: '1d8',  range: '150/600', cost_cp: 5000, weight_kg: 1.5 }, # Arco longo 50 po, 1,5 kg
    'arco-longo'        => { type: 'ranged', hands: 2, heavy: true,                             category: 'martial', damage_die: '1d8',  range: '150/600', cost_cp: 5000, weight_kg: 1.5 },
    'net'               => { type: 'ranged', hands: 1, special: true,                            category: 'martial', damage_die: '',     range: '5/15',   cost_cp: 100,  weight_kg: 1.5 }, # Rede 1 po, 1,5 kg
    'rede'              => { type: 'ranged', hands: 1, special: true,                            category: 'martial', damage_die: '',     range: '5/15',   cost_cp: 100,  weight_kg: 1.5 }
  }.freeze

  # @deprecated_request_time_source Preferir `Item` + `ItemArmorPropsMapper` em
  # `EquipmentRules.ac_for`; manter esta tabela só como fallback até remoção.
  ARMOR_TABLE = {
    # (mantida como estava; se quiser adiciono custo/peso da armadura também)
    'padded'           => { cat: 'light',  base: 11, dex_cap: nil, stealth_dis: true,  str_req: nil },
    'leather'          => { cat: 'light',  base: 11, dex_cap: nil, stealth_dis: false, str_req: nil },
    'studded-leather'  => { cat: 'light',  base: 12, dex_cap: nil, stealth_dis: false, str_req: nil },
    'hide'             => { cat: 'medium', base: 12, dex_cap: 2,  stealth_dis: false, str_req: nil },
    'chain-shirt'      => { cat: 'medium', base: 13, dex_cap: 2,  stealth_dis: false, str_req: nil },
    'scale-mail'       => { cat: 'medium', base: 14, dex_cap: 2,  stealth_dis: true,  str_req: nil },
    'breastplate'      => { cat: 'medium', base: 14, dex_cap: 2,  stealth_dis: false, str_req: nil },
    'half-plate'       => { cat: 'medium', base: 15, dex_cap: 2,  stealth_dis: true,  str_req: nil },
    'ring-mail'        => { cat: 'heavy',  base: 14, dex_cap: 0,  stealth_dis: true,  str_req: nil },
    'chain-mail'       => { cat: 'heavy',  base: 16, dex_cap: 0,  stealth_dis: true,  str_req: 13 },
    'splint'           => { cat: 'heavy',  base: 17, dex_cap: 0,  stealth_dis: true,  str_req: 15 },
    'plate'            => { cat: 'heavy',  base: 18, dex_cap: 0,  stealth_dis: true,  str_req: 15 },
  }.freeze

  # Itens genéricos (extensível)
  # Ex.: 'corda-de-seda-15-m' => { cost_cp: 1000, weight_kg: 2.5 }
  ITEM_TABLE = {
    # (adicione aqui com o mesmo esquema quando quiser cobrir o bloco inteiro de “Equipamento”)
  }.freeze

  SHIELD_INDEXES = ['shield', 'escudo'].freeze

  class << self
    # ======= NOVO: utilidades de preço/peso =======
    def cp(amount, unit)
      (amount.to_f * CURRENCY[unit.to_s.downcase]).to_i
    end

    def format_currency(cp_amount)
      # Converte cp -> po/pp/pc amigável (prioriza po/pp)
      po, rem = cp_amount.divmod(100)
      pp, pc = rem.divmod(10)
      parts = []
      parts << "#{po} po" if po > 0
      parts << "#{pp} pp" if pp > 0
      parts << "#{pc} pc" if pc > 0 || parts.empty?
      parts.join(' ')
    end

    def item_weight_lb(item)
      kg = item_weight_kg(item)
      kg.nil? ? nil : (kg.to_f * LB_PER_KG).round(2)
    end

    # Peso de UMA unidade. O líquido guardado pesa junto (14/09, decisão do
    # mestre: 1 kg por litro) — o Barril de 160 L de água vai de 35 kg a 195.
    def item_weight_kg(item)
      empty_item_weight_kg(item) + liquid_weight_kg(item)
    end

    # Litros guardados × 1 kg. Só a LINHA da ficha tem conteúdo; o item do
    # catálogo pesa zero aqui.
    def liquid_weight_kg(item)
      return 0.0 unless item.respond_to?(:props_json)

      h = (item.props_json || {})[SheetItem::LIQUID_PROP]
      h.is_a?(Hash) ? [h['amount_l'].to_f, 0.0].max * SheetItem::LIQUID_KG_PER_L : 0.0
    rescue StandardError
      0.0
    end

    def empty_item_weight_kg(item)
      # Preferir coluna do banco quando existir
      if item.respond_to?(:weight_kg) && !item.weight_kg.nil?
        return item.weight_kg.to_f
      end
      key = normalize_index(item)
      db_item = item.respond_to?(:item) && item.item ? item.item : nil
      # Evita N+1: serialização de `Item` já passa o record — não refazer find_by no mesmo id.
      if !db_item && defined?(Item) && item.is_a?(Item)
        db_item = item
      elsif !db_item && defined?(Item)
        cand = Item.find_by(api_index: key)
        db_item = cand if cand
      end
      if db_item&.respond_to?(:weight_kg) && !db_item.weight_kg.nil?
        return db_item.weight_kg.to_f
      end
      if db_item&.weapon?
        mapped = ItemWeaponPropsMapper.from_item(db_item)
        return mapped[:weight_kg].to_f if mapped&.dig(:weight_kg)
      end
      if WEAPON_TABLE[key] && WEAPON_TABLE[key][:weight_kg]
        return WEAPON_TABLE[key][:weight_kg].to_f
      end
      if ITEM_TABLE[key] && ITEM_TABLE[key][:weight_kg]
        return ITEM_TABLE[key][:weight_kg].to_f
      end
      # fallback via props_json
      props = safe_props(item)
      (props['weight_kg'] || props['weight'] || 0).to_f
    end

    def item_cost_cp(item)
      # Preferir coluna normalizada do banco quando existir
      if item.respond_to?(:value_gp) && !item.value_gp.nil?
        return (item.value_gp.to_f * 100).to_i
      end
      key = normalize_index(item)
      db_item = item.respond_to?(:item) && item.item ? item.item : nil
      if !db_item && defined?(Item) && item.is_a?(Item)
        db_item = item
      elsif !db_item && defined?(Item)
        cand = Item.find_by(api_index: key)
        db_item = cand if cand
      end
      if db_item&.respond_to?(:value_gp) && !db_item.value_gp.nil?
        return (db_item.value_gp.to_f * 100).to_i
      end
      if db_item&.weapon?
        mapped = ItemWeaponPropsMapper.from_item(db_item)
        return mapped[:cost_cp].to_i if mapped&.dig(:cost_cp)
      end
      if WEAPON_TABLE[key] && WEAPON_TABLE[key][:cost_cp]
        return WEAPON_TABLE[key][:cost_cp].to_i
      end
      if ITEM_TABLE[key] && ITEM_TABLE[key][:cost_cp]
        return ITEM_TABLE[key][:cost_cp].to_i
      end
      # fallback via props_json (aceita { cost_cp: 123 } OU { cost: {amount: 5, unit: 'po'} })
      props = safe_props(item)
      if props['cost_cp']
        return props['cost_cp'].to_i
      elsif props['cost'].is_a?(Hash)
        return cp(props['cost']['amount'], props['cost']['unit'] || 'pc')
      end
      0
    end

    # Soma custo/peso de uma coleção (Array de objetos de inventário)
    def inventory_totals(items)
      total_cp = 0
      total_kg = 0.0
      Array(items).each do |it|
        qty = (it.respond_to?(:quantity) ? it.quantity : it[:quantity] rescue 1).to_i
        qty = 1 if qty <= 0
        total_cp += item_cost_cp(it) * qty
        total_kg += item_weight_kg(it) * qty
      end
      { cost_cp: total_cp, weight_kg: total_kg, cost_human: format_currency(total_cp) }
    end

    def safe_props(item)
      # Suporta AR Item com coluna props (JSONB) e sheet_items.props_json
      if item.respond_to?(:props)
        item.props || {}
      elsif item.respond_to?(:props_json)
        item.props_json || {}
      elsif item.is_a?(Hash)
        item[:props] || item[:props_json] || {}
      else
        {}
      end
    end

    # ======= (resto da classe mantém igual) =======

    def proficiencies_for(sheet)
      meta = sheet.metadata || {}
      cs = (meta['class_summary'] || {})
      rs = (meta['race_summary']  || {})
      armor = [*(cs['armor_proficiencies'] || []), *Array(rs.dig('proficiencies','armor') || [])].map(&:to_s)
      weapons = [*(cs['weapon_proficiencies'] || []), *Array(rs.dig('proficiencies','weapons') || [])].map(&:to_s)
      tools = [*(cs['tools'] || []), *Array(rs.dig('proficiencies','tools') || [])].map(&:to_s)
      { armor: armor, weapons: weapons, tools: tools }
    end

    def allowed_armor_categories(sheet)
      prof = proficiencies_for(sheet)
      ProficiencyResolver.resolve_armor_categories(prof[:armor])
    end

    def allowed_weapon_profile(sheet)
      prof = proficiencies_for(sheet)
      ProficiencyResolver.resolve_weapons(prof[:weapons])
    end

    def is_shield?(item)
      return false unless item
      key = normalize_index(item)
      SHIELD_INDEXES.include?(key)
    end

    def ac_for(sheet:, armor_item:, shield_item:)
      dex_mod = CharacterRules.modifier(sheet.dex)

      armor_category = 'none'
      stealth_disadvantage = false
      speed_penalty = false
      armor_data = nil

      if armor_item
        key = normalize_index(armor_item)
        armor_data = ARMOR_TABLE[key]
        unless armor_data
          db_armor = armor_item.respond_to?(:item) && armor_item.item&.armor? ? armor_item.item : nil
          if !db_armor && defined?(Item)
            cand = Item.find_by(api_index: key)
            db_armor = cand if cand&.armor?
          end
          armor_data = ItemArmorPropsMapper.from_item(db_armor) if db_armor
        end
        # Armadura MÁGICA homebrew: o nome não está na ARMOR_TABLE ("Armadura
        # de coura de marmota +2"), mas o MagicItem declara a BASE em
        # `sub_category` (studded-leather) — vocabulário do editor, 1:1 com as
        # chaves da tabela. Sem isto a ficha caía em 10+DES e o +2 do efeito
        # somava por cima do corpo nu em vez do Couro Batido.
        if armor_data.nil? && defined?(MagicItem)
          mi_sub = MagicItem.find_by(slug: key)&.sub_category.to_s.strip.downcase.tr('_', '-')
          armor_data = ARMOR_TABLE[mi_sub] if mi_sub.present?
        end
        if armor_data
          base = armor_data[:base]
          cap = armor_data[:dex_cap]
          dex_bonus = cap.nil? ? dex_mod : [dex_mod, cap].min
          ac = base + dex_bonus
          source = armor_item.respond_to?(:item_name) ? armor_item.item_name : key
          armor_category = armor_data[:cat].to_s
          stealth_disadvantage = !!armor_data[:stealth_dis]
          # 5e: armaduras com requisito de FOR não atendido aplicam -10 ft de
          # deslocamento (a regra "speed_penalty" do summary).
          if armor_data[:str_req] && sheet.str.to_i < armor_data[:str_req].to_i
            speed_penalty = true
          end
        else
          ac = 10 + dex_mod
          source = 'Sem armadura'
        end
      else
        ac = 10 + dex_mod
        source = 'Sem armadura'
      end

      if shield_item
        shield_bonus = 2
        db_shield = if shield_item.respond_to?(:item) && shield_item.item&.shield?
                      shield_item.item
                    elsif defined?(Item)
                      cand = Item.find_by(api_index: normalize_index(shield_item))
                      cand if cand&.shield?
                    end
        shield_bonus = ItemArmorPropsMapper.shield_bonus_from_item(db_shield) if db_shield
        # Escudo também pode impor desvantagem em Furtividade (o "Escudo Grande"
        # da mesa, 14/09). Soma com a da armadura: basta um dos dois.
        stealth_disadvantage ||= ItemArmorPropsMapper.shield_stealth_dis_from_item(db_shield) if db_shield
        ac += shield_bonus
        source = "#{source} + Escudo"
      end

      {
        ac: ac,
        source: source,
        armor_category: armor_category,
        armor_equipped: armor_category != 'none',
        stealth_disadvantage: stealth_disadvantage,
        speed_penalty: speed_penalty,
        str_requirement: armor_data ? armor_data[:str_req] : nil
      }
    end

    # SheetItem.category pode vir em EN (`weapon`) ou PT-BR (`Armas`) quando a bolsa grava a categoria de UI.
    def sheet_item_weapon_category?(category)
      c = category.to_s.downcase.strip
      return true if c.include?('weapon')
      return true if c == 'armas' || c == 'arma'

      false
    end

    # MagicItem#category — escudo para empilhamento de bônus de CA tipado (escudo vs mágico).
    def magic_item_shield_category?(category)
      c = category.to_s.downcase
      c.include?('shield') || c.include?('escudo')
    end

    def is_weapon?(item)
      return false unless item
      key = normalize_index(item)
      return true if WEAPON_TABLE.key?(key)
      sheet_item_weapon_category?(item.category)
    end

    def normalize_index(item)
      key = (item.respond_to?(:item_index) ? item.item_index : item[:item_index] rescue nil) ||
            (item.respond_to?(:item_name)  ? item.item_name  : item[:item_name]  rescue '') ||
            item.to_s
      key.to_s.downcase.strip
         .gsub(' ', '-')
         .gsub(/ç/,'c').gsub(/á|à|ã|â/,'a').gsub(/é|ê/,'e').gsub(/í/,'i').gsub(/ó|ô|õ/,'o').gsub(/ú/,'u')
    end

    # Slot EXPLÍCITO escolhido pelo mestre no catálogo (vestuário mundano).
    # Existe para o front não precisar adivinhar o slot pelo NOME do item — a
    # heurística só continua valendo para itens sem esse vínculo (PHB/legado).
    # @return [String, nil] ex.: 'cloak'
    def equip_slot(item)
      return nil unless item

      # ROUPA MÁGICA (03/11): o editor de item mágico declara a roupa completa
      # por `sub_category: 'clothing'` no registro gêmeo (mesmo slug). Só nas
      # linhas mágicas — o mesmo gate do `uses`, para não consultar toda linha.
      if magic_line?(item) && item.respond_to?(:magic_twin_sub_category) &&
         item.magic_twin_sub_category.to_s.strip.downcase == 'clothing'
        return 'clothing'
      end

      db_item = item.respond_to?(:item) ? item.item : nil
      # Mesmo guard de N+1 de `weapon_props`: sem FK resolvida não vale um
      # find_by por linha do inventário.
      already_resolved = item.respond_to?(:item_id) && item.item_id.present?
      if !db_item && !already_resolved && defined?(Item)
        db_item = Item.find_by(api_index: normalize_index(item))
      end
      return nil unless db_item

      # Canonicaliza na SAÍDA: o catálogo tem `equip_slot: 'quiver'` gravado de
      # antes da fusão em `back`, e devolver o slot morto faria o front sugerir
      # uma casa que já não existe. Traduzir aqui evita reescrever o catálogo.
      bruto = (db_item.props || {})['equip_slot'].presence
      # ROUPA (16/09): o tipo "Roupas" do editor geral grava `category: 'clothes'`,
      # e a classificação de 14/09 marcou assim as roupas do SRD — sem carimbar
      # slot, porque a ficha não tinha casa de roupa. Leitor TOLERANTE pela
      # CATEGORIA (declarada, não nome), o que dispensa um rake em prod.
      bruto ||= 'clothing' if db_item.kind.to_s == 'gear' && db_item.category.to_s == 'clothes'
      bruto && SheetItem.canonicalize_slot(bruto)
    end

    # Props de EQUIPAMENTO DE MONTARIA vindas do catálogo (sela, barda, alforje,
    # freio). Mesmo caminho e mesmo guard de N+1 do `equip_slot`.
    #
    # Existe porque `sheet_items.props_json` é estado da INSTÂNCIA — não carrega
    # o `mount_slot` que o catálogo carimba. Sem isto, uma sela na mochila não
    # aparece no seletor da montaria.
    #
    # @return [Hash, nil] ex.: { 'mount_slot' => 'saddle' }
    def mount_props(item)
      return nil unless item

      db_item = item.respond_to?(:item) ? item.item : nil
      already_resolved = item.respond_to?(:item_id) && item.item_id.present?
      if !db_item && !already_resolved && defined?(Item)
        db_item = Item.find_by(api_index: normalize_index(item))
      end
      return nil unless db_item

      props = db_item.props || {}
      slot = props['mount_slot'].presence
      return nil unless slot

      {
        'mount_slot' => slot,
        'capacity_lb' => props['capacity_lb'].presence,
        'barding_of' => props['barding_of'].presence,
      }.compact
    end

    # PEÇAS DO PERSONAGEM LPC declaradas no catálogo pelo mestre (02/10): a ligação item → peça do paper doll do
    # mapa ("vamos ligar o catálogo de itens às peças LPC"). Mesmo caminho e mesmo guard de N+1 do `equip_slot`.
    # Ausente = o front deduz a peça do TIPO do item (a arma pelo desenho do chibi; a armadura, a padrão da casa).
    # 05/10: cada ARMADURA e ESCUDO do catálogo tem o MODELO dele aqui (semeado de `config/lpc_modelos.yml` pelo
    # api_index — a mesa: "vamos associar os modelos pelo banco de dados"); a armadura mágica, o da base.
    #
    # @return [Array<Hash>, nil] ex.: [{ 'parte' => 'lpc:torso_armour_plate', 'cor' => { 'metal' => 'gold' } }]
    def lpc_pecas(item)
      return nil unless item

      db_item = item.respond_to?(:item) ? item.item : nil
      already_resolved = item.respond_to?(:item_id) && item.item_id.present?
      if !db_item && !already_resolved && defined?(Item)
        db_item = Item.find_by(api_index: normalize_index(item))
      end
      (db_item && sanitize_lpc_pecas((db_item.props || {})['lpc_pecas'])) || lpc_pecas_do_magico(item)
    end

    # A ARMADURA MÁGICA (05/10): a linha dela no catálogo é uma casca — o registro é `magic_items` (mesmo slug). O
    # modelo é o declarado no item mágico ou, sem ele, o da ARMADURA-BASE (`sub_category` = o api_index EXATO dela).
    # Só a linha mágica VESTIDA numa casa de armadura ou de escudo consulta: o inventário não paga duas buscas por linha.
    def lpc_pecas_do_magico(item)
      return nil unless defined?(MagicItem) && item.respond_to?(:props_json) && item.respond_to?(:slot)
      return nil unless CASAS_COM_MODELO_LPC.include?(item.slot.to_s)
      return nil unless ActiveModel::Type::Boolean.new.cast((item.props_json || {})['magical'])

      magico = MagicItem.find_by(slug: normalize_index(item))
      return nil unless magico

      proprias = sanitize_lpc_pecas((magico.properties || {})['lpc_pecas'])
      return proprias if proprias

      base = magico.sub_category.present? ? Item.find_by(api_index: magico.sub_category.to_s) : nil
      base && sanitize_lpc_pecas((base.props || {})['lpc_pecas'])
    end

    # Só o que o front sabe desenhar: `parte` (identificador) e `cor` (material → nome de paleta), até 8 peças.
    # Sanitiza na SAÍDA — o `props` do catálogo é livre e o que sai daqui vai para a foto de TODOS os tokens.
    def sanitize_lpc_pecas(raw)
      return nil unless raw.is_a?(Array)

      pecas = raw.first(8).filter_map do |peca|
        next unless peca.is_a?(Hash)

        peca = peca.stringify_keys
        parte = peca['parte'].to_s
        # do recorte escrito à mão (`placas`) ou da BIBLIOTECA do LPC (`lpc:<id da definição>`)
        next unless parte.match?(/\A(lpc:)?[a-zA-Z0-9_]{1,80}\z/)

        bruto = peca['cor'].is_a?(Hash) ? peca['cor'].stringify_keys : {}
        cor = bruto.select { |m, v| LPC_MATERIAIS.include?(m) && v.to_s.match?(/\A[a-z_]{1,24}\z/) }
                   .transform_values(&:to_s)
        cor.empty? ? { 'parte' => parte } : { 'parte' => parte, 'cor' => cor }
      end
      pecas.presence
    end

    # As CORES DO EXEMPLAR (05/10, a mesa: "as cores delas devem ser customizáveis para o player na área de
    # equipamentos"): `props_json['lpc_cores']` do item na ficha — por peça do modelo, o material → nome de paleta.
    # `{ "lpc:torso_armour_leather" => { "cloth" => "red", "metal" => "gold" } }`. Até 8 peças; só pano, metal e madeira
    # (o corpo, o cabelo e o olho são do personagem). O espelho do front é `lpcCoresDoExemplar.ts`.
    def sanitize_lpc_cores(raw)
      raw = raw.to_unsafe_h if raw.respond_to?(:to_unsafe_h)
      return nil unless raw.is_a?(Hash)

      out = raw.first(8).each_with_object({}) do |(parte, cores), acc|
        parte = parte.to_s
        next unless parte.match?(/\A(lpc:)?[a-zA-Z0-9_]{1,80}\z/)

        cores = cores.to_unsafe_h if cores.respond_to?(:to_unsafe_h)
        next unless cores.is_a?(Hash)

        cor = cores.stringify_keys
                   .select { |m, v| LPC_MATERIAIS_DO_EXEMPLAR.include?(m) && v.to_s.match?(/\A[a-z_]{1,24}\z/) }
                   .transform_values(&:to_s)
        acc[parte] = cor if cor.any?
      end
      out.presence
    end

    # Props de RECIPIENTE de munição, do catálogo.
    #
    # PHB cap. 5: "sacar a munição de uma aljava, BOLSA, OU OUTRO RECIPIENTE faz
    # parte do ataque". A aljava guarda até 20 flechas; o porta-virotes, até 20
    # virotes.
    #
    # O vocabulário já EXISTIA e ninguém lia: a aljava do catálogo declara
    # `equipment_slot: quiver` e `ammunition_types: [flecha, virote]` desde
    # sempre. Inventar chaves novas aqui criaria uma segunda grafia para a mesma
    # coisa — o defeito que já custou caro neste projeto. `ammunition_capacity`
    # é a única chave nova, porque capacidade não era declarada em lado nenhum.
    #
    # `ammunition_types` é LISTA porque uma bolsa guarda pedra de funda E agulha
    # de zarabatana — no PHB elas dividem o mesmo recipiente.
    def ammunition_container_props(item)
      return nil unless item

      db_item = item.respond_to?(:item) ? item.item : nil
      already_resolved = item.respond_to?(:item_id) && item.item_id.present?
      if !db_item && !already_resolved && defined?(Item)
        db_item = Item.find_by(api_index: normalize_index(item))
      end
      return nil unless db_item

      props = db_item.props || {}
      return nil unless props['equipment_slot'].to_s == 'quiver'

      {
        'ammunition_types' => Array(props['ammunition_types']).map(&:to_s).reject(&:blank?),
        'ammunition_capacity' => props['ammunition_capacity'].presence&.to_i,
      }.compact
    end

    # Usos de um item consumivel-por-uso, do catalogo.
    #
    # PHB cap. 5, Kit de Primeiros Socorros: "material suficiente para DEZ USOS.
    # Usando uma acao, voce pode gastar um uso do kit para estabilizar uma
    # criatura que tenha 0 pontos de vida". Kit de herbalismo, de envenenador e
    # afins seguem a mesma forma quando a mesa quiser limitar.
    #
    # `uses_recharge` usa os MESMOS tokens do item magico (`long`/`short`), que
    # sao os do ResourceCatalog — um uso de kit e uma carga de varinha sao a
    # mesma mecanica: um contador que gasta e volta no descanso.
    def uses_props(item)
      return nil unless item

      db_item = item.respond_to?(:item) ? item.item : nil
      already_resolved = item.respond_to?(:item_id) && item.item_id.present?
      if !db_item && !already_resolved && defined?(Item)
        db_item = Item.find_by(api_index: normalize_index(item))
      end
      return nil unless db_item

      props = db_item.props || {}
      max = props['uses_max'].presence&.to_i
      recharge = props['uses_recharge']

      # ⚠️ ITEM MÁGICO: as cargas são declaradas em `magic_items.charges` /
      # `.recharge`, e NADA as espelha em `items.props`. Sem esta ponte o cano
      # de usos não via carga nenhuma e todo item mágico com cargas ficava
      # inerte — medido: dos 2 itens com `charges > 0`, os 2 tinham
      # `uses_max` nulo no espelho.
      #
      # Ler o MagicItem aqui (em vez de migrar o espelho) segue o mesmo desenho
      # já usado para `requires_attunement`: MagicItem é a AUTORIDADE, `Item` é
      # espelho que diverge. Assim vale para o que já existe e para o que o
      # mestre criar depois, sem backfill.
      if (max.nil? || !max.positive?) && magic_line?(item)
        mi = magic_item_for_uses(db_item)
        if mi
          max = mi.charges.to_i
          recharge = mi.recharge if recharge.blank?
        end
      end
      return nil unless max&.positive?

      {
        'uses_max' => max,
        'uses_recharge' => MagicItemCatalog.normalize_recharge(recharge),
      }.compact
    end

    # A LINHA da ficha é de item mágico? O front marca `props_json['magical']`
    # em tudo que é mágico, e é esse o portão da consulta abaixo.
    #
    # ⚠️ Sem este gate a busca correria em TODA linha sem `uses_max` — ~90 por
    # bolsa numa caixa de 1 CPU. Com ele, corre só nos poucos itens mágicos.
    def magic_line?(item)
      props = item.respond_to?(:props_json) ? item.props_json : nil
      return false unless props.is_a?(Hash)

      ActiveModel::Type::Boolean.new.cast(props['magical']).present? ||
        props['magic_item_slug'].present?
    end

    # MagicItem correspondente ao espelho, por slug e depois por nome (a mesma
    # ordem do serviço de sintonia).
    #
    # ⚠️ SEM memoização: `EquipmentRules` é singleton de classe (`class << self`),
    # então uma ivar aqui sobreviveria entre REQUISIÇÕES no Puma — o mestre
    # editaria as cargas e o valor velho ficaria preso até reiniciar. Foi o que
    # o spec "item sem cargas continua sem usos" pegou.
    def magic_item_for_uses(db_item)
      return nil unless defined?(MagicItem)

      MagicItem.find_by(slug: db_item.api_index.to_s) ||
        (db_item.name.present? ? MagicItem.where('lower(name) = ?', db_item.name.downcase).first : nil)
    end

    def weapon_props(item)
      return nil unless item
      key = normalize_index(item)

      db_item = item.respond_to?(:item) && item.item&.weapon? ? item.item : nil
      # Guard do N+1: se o SheetItem já tem `item_id` (associação canônica
      # resolvida — e, por includes(:item), pré-carregada), o `item.item` acima é
      # a fonte de verdade. Se ele não é arma, NÃO vale um `find_by(api_index:)`
      # por linha para adivinhar — o vínculo do FK já é definitivo. O fallback só
      # serve a itens SEM vínculo (manuais/legado referenciados só por string).
      already_resolved = item.respond_to?(:item_id) && item.item_id.present?
      if !db_item && !already_resolved && defined?(Item)
        cand = Item.find_by(api_index: key)
        db_item = cand if cand&.weapon?
      end
      if db_item
        mapped = ItemWeaponPropsMapper.from_item(db_item)
        return mapped if mapped.present?
      end

      row = WEAPON_TABLE[key]
      unless row
        props = safe_props(item)
        return {
          type: props['type'] || (props['ranged'] ? 'ranged' : 'melee'),
          hands: (props['hands'] || (props['two_handed'] ? 2 : 1)).to_i,
          light: !!props['light'],
          finesse: !!props['finesse'],
          versatile: !!props['versatile'],
          category: props['category'],
          damage_die: props['damage_die'],
          versatile_die: props['versatile_die'],
          heavy: !!props['heavy'],
          reach: !!props['reach'],
          loading: !!props['loading'],
          special: !!props['special'],
          thrown: !!props['thrown'],
          range: props['range'],
          # novos campos (se vierem via props_json):
          cost_cp: props['cost_cp'],
          weight_kg: props['weight_kg']
        }
      end
      row
    end
  end
end
