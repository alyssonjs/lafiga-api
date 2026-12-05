# frozen_string_literal: true

module Assistente
  # Confere a PROPOSTA da forja do ZaraGod (06/12/2026): um item MÁGICO (`MagicItem`, os efeitos do motor ou os
  # parâmetros canônicos) ou um item COMUM (`Item` do compêndio: arma, armadura, ferramenta…, opcionalmente a partir
  # de um item BASE do catálogo, de quem herda as `props`). Nada é gravado aqui.
  #
  #   Assistente::ValidaItem.call(proposta) # => { erros: [], avisos: [], resolvida: { tipo:, magico: | comum: } }
  class ValidaItem
    KINDS_COMUNS = %w[weapon armor shield gear tool consumable ammunition book material treasure].freeze
    NUMEROS_DO_EFEITO = %w[value flat spell_level save_dc charge_cost turns].freeze
    LISTAS_DO_EFEITO = %w[damage_types conditions abilities skills].freeze
    RARIDADES_PT = { 'comum' => 'common', 'incomum' => 'uncommon', 'raro' => 'rare', 'rara' => 'rare',
                     'muito raro' => 'very-rare', 'muito rara' => 'very-rare', 'lendario' => 'legendary',
                     'lendaria' => 'legendary', 'lendário' => 'legendary', 'lendária' => 'legendary',
                     'artefato' => 'artifact' }.freeze

    # O vocabulário do combate da sessão (05/12/2026): o que o front e o `MagicItemRules` leem. Fora daqui o item
    # grava, mas não funciona na mesa (a arma sai "perfurante", a CA "10+DES (?)", a condição não pega).
    ATRIBUTOS = { 'str' => 'str', 'for' => 'str', 'forca' => 'str', 'dex' => 'dex', 'des' => 'dex', 'destreza' => 'dex',
                  'con' => 'con', 'constituicao' => 'con', 'int' => 'int', 'inteligencia' => 'int', 'wis' => 'wis',
                  'sab' => 'wis', 'sabedoria' => 'wis', 'cha' => 'cha', 'car' => 'cha', 'carisma' => 'cha' }.freeze
    CONDICOES = %w[agarrado amedrontado atordoado caído cego enfeitiçado envenenado incapacitado inconsciente
                   invisível paralisado petrificado restringido surdo].freeze
    PERICIAS = ['acrobacia', 'arcanismo', 'atletismo', 'atuação', 'enganação', 'furtividade', 'história',
                'intimidação', 'intuição', 'investigação', 'lidar com animais', 'medicina', 'natureza', 'percepção',
                'persuasão', 'prestidigitação', 'religião', 'sobrevivência'].freeze
    DANO_DA_ARMA = { 'cortante' => 'cortante', 'slashing' => 'cortante', 'perfurante' => 'perfurante',
                     'piercing' => 'perfurante', 'concussao' => 'concussao', 'bludgeoning' => 'concussao' }.freeze
    PROPRIEDADES_DA_ARMA = { 'finesse' => 'finesse', 'acuidade' => 'finesse', 'light' => 'light', 'leve' => 'light',
                             'heavy' => 'heavy', 'pesada' => 'heavy', 'thrown' => 'thrown', 'arremesso' => 'thrown',
                             'versatile' => 'versatile', 'versatil' => 'versatile', 'two-handed' => 'two-handed',
                             'duas maos' => 'two-handed', 'duas-maos' => 'two-handed', 'reach' => 'reach',
                             'alcance' => 'reach', 'loading' => 'loading', 'recarga' => 'loading',
                             'carregamento' => 'loading', 'ammunition' => 'ammunition', 'municao' => 'ammunition',
                             'special' => 'special', 'especial' => 'special' }.freeze
    DEX_CAP_DA_ARMADURA = { 'light' => nil, 'medium' => 2, 'heavy' => 0 }.freeze
    SO_NA_ARMA = %w[attack_bonus damage_bonus_flat damage_bonus_dice weapon_is_magical damage_type_override
                    apply_condition target_vulnerability].freeze
    DADO = /\A\d+d\d+\z/

    def self.call(proposta)
      new(proposta).call
    end

    def initialize(proposta)
      p = proposta.respond_to?(:to_unsafe_h) ? proposta.to_unsafe_h : proposta
      @p = (p || {}).to_h.deep_stringify_keys
      @erros = []
      @avisos = []
    end

    def call
      resolvida = case @p['tipo']
                  when 'magico' then { tipo: 'magico', magico: magico(@p['magico'] || {}) }
                  when 'comum' then { tipo: 'comum', comum: comum(@p['comum'] || {}) }
                  else
                    @erros << "tipo deve ser 'magico' ou 'comum'."
                    {}
                  end
      { erros: @erros, avisos: @avisos, resolvida: resolvida }
    end

    private

    def numero(v, onde)
      return nil if v.nil? || v.to_s.strip.empty?
      return v if v.is_a?(Numeric)
      if v.to_s =~ /\A-?\d+(\.\d+)?\z/
        f = v.to_s.to_f
        return f == f.to_i ? f.to_i : f
      end

      @erros << "#{onde}: precisa ser um número (sem unidade)."
      nil
    end

    def chave(v)
      I18n.transliterate(v.to_s.strip.downcase).tr('_', ' ').squeeze(' ')
    end

    def raridade(v)
      MagicItemCatalog.normalize_rarity(RARIDADES_PT.fetch(v.to_s.strip.downcase.tr('_-', '  ').squeeze(' '), v))
    end

    def nome!(nome, ja_existe)
      @erros << 'falta o nome.' if nome.empty?
      @erros << "já existe um item chamado '#{nome}' no compêndio; use outro nome." if nome.present? && ja_existe
    end

    # ---- mágico -------------------------------------------------------------------------------------------------
    def magico(m)
      nome = m['nome'].to_s.strip
      nome!(nome, MagicItem.exists?(slug: MagicItem.new.parameterize(nome)) ||
                  MagicItem.where('LOWER(name) = ?', nome.downcase).exists?)
      raridade = raridade(m['raridade'])
      @erros << "raridade inválida (use #{MagicItemCatalog::RARITIES.join(', ')})." unless raridade
      categoria = MagicItemCatalog.normalize_category(m['categoria'])
      @erros << "categoria inválida (use #{MagicItemCatalog::CATEGORIES.join(', ')})." unless categoria
      @erros << 'falta a descrição.' if m['descricao'].to_s.strip.empty?
      # O combate soma o "+N" do NOME e o do efeito: o bônus mora só no efeito (ac_bonus/attack_bonus).
      @erros << "tire o \"+N\" do nome: o bônus vai só no efeito, senão o combate soma duas vezes." if nome =~ /\+\s*\d/
      # O combate reconhece o escudo pelo NOME ("escudo"); sem a palavra, ele vira a armadura vestida.
      @erros << "escudo: o nome precisa ter a palavra 'Escudo' (o combate o acha pelo nome)." if categoria == 'shield' && nome !~ /escudo/i
      cargas = numero(m['cargas'], 'cargas')&.to_i
      lista = efeitos(Array(m['efeitos']), categoria)
      if lista.any? { |e| e.is_a?(Hash) && e['charge_cost'].to_i.positive? } && !cargas.to_i.positive?
        @erros << 'há efeito com charge_cost, mas o item não tem cargas (cargas e recarga).'
      end
      {
        nome: nome, raridade: raridade, categoria: categoria, sub_categoria: base_do_magico(categoria, m['sub_categoria']),
        maravilhoso: ActiveModel::Type::Boolean.new.cast(m['maravilhoso']) || false,
        sintonizacao: ActiveModel::Type::Boolean.new.cast(m['sintonizacao']) || false,
        nota_de_sintonizacao: m['nota_de_sintonizacao'].presence,
        valor_po: numero(m['valor_po'], 'valor_po'), peso_kg: numero(m['peso_kg'], 'peso_kg'),
        cargas: cargas, recarga: m['recarga'].presence,
        amaldicoado: ActiveModel::Type::Boolean.new.cast(m['amaldicoado']) || false, maldicao: m['maldicao'].presence,
        descricao: m['descricao'].to_s.strip, efeitos: lista
      }
    end

    # A arma ou armadura BASE de um item mágico mora no `sub_category`: a arma pelo índice em inglês (`dagger`,
    # `longbow`: o que o front resolve) e a armadura pelo `api_index` exato. Aceita o índice do catálogo em
    # português e troca pelo certo.
    def base_do_magico(categoria, sub)
      sub = sub.to_s.strip
      return sub.presence unless %w[weapon armor shield].include?(categoria)

      kinds = categoria == 'weapon' ? %w[weapon] : %w[armor shield]
      if sub.empty?
        # Sem a base o combate não acha dado, tipo de dano nem CA ("?" no ataque, "10+DES (?)" na CA).
        @erros << 'falta a sub_categoria (a arma ou armadura base): sem ela o combate não acha dano nem CA.' unless categoria == 'shield'
        return nil
      end
      base = Item.where(kind: kinds).where("api_index = :s OR props->'aliases' ? :s", s: sub).first ||
             Item.where(kind: kinds).where('LOWER(name) = ?', sub.downcase).first
      unless base
        @erros << "sub_categoria '#{sub}' não é uma #{categoria == 'weapon' ? 'arma' : 'armadura'} do catálogo; " \
                  'busque com busca_no_catalogo tipo item.'
        return sub
      end
      categoria == 'weapon' ? (Array(base.props&.dig('aliases')).first.presence || base.api_index) : base.api_index
    end

    def efeitos(lista, categoria = nil)
      lista.each_with_index.map do |bruto, i|
        e = bruto.to_h.stringify_keys
        kind = e['kind'].to_s
        onde = "efeitos[#{i}] (#{kind.presence || 'sem kind'})"
        parametro = nil
        if ParametroDeItem::EFEITOS_DO_MOTOR.include?(kind)
          @avisos << "#{e['name'] || kind}: passive_feature é descrita, não roda sozinha no combate." if kind == 'passive_feature'
        elsif (parametro = ParametroDeItem.find_by(chave: kind))
          @avisos << "#{parametro.nome}: parâmetro da mesa (#{kind}); o mestre aplica, o motor não roda sozinho."
        else
          @erros << "#{onde}: kind desconhecido. Use um efeito do motor ou um parâmetro (lista_parametros), " \
                    'ou crie o parâmetro com cria_parametro.'
          next e
        end
        # turns/save/mode: os do motor (apply_condition, target_vulnerability, ignore_difficult_terrain).
        fora = e.keys - ParametroDeItem::CAMPOS - %w[kind] - (parametro ? [] : %w[turns save mode])
        @erros << "#{onde}: campos fora do cadastro (#{fora.join(', ')})." if fora.any?
        NUMEROS_DO_EFEITO.each do |c|
          next unless e.key?(c) && !e[c].is_a?(Numeric) && ![true, false].include?(e[c]) # weapon_is_magical: true

          e[c] = numero(e[c].to_s.delete_prefix('+'), "#{onde}.#{c}")
        end
        LISTAS_DO_EFEITO.each { |c| e[c] = Array(e[c]).map(&:to_s) if e.key?(c) }
        confere_do_motor!(e, onde, categoria) unless parametro
        # O parâmetro da mesa leva o nome e o que faz, para a ficha e o compêndio mostrarem sem o motor.
        parametro ? { 'name' => parametro.nome, 'desc' => parametro.descricao }.merge(e.slice(*ParametroDeItem::CAMPOS)).merge('kind' => kind) : e
      end
    end

    # O formato de cada efeito do motor que o combate da sessão lê (`MagicItemRules`, `magicItemEffects.ts`,
    # `weaponBonusDamageRuntime`, `onHitEffectRuntime`, `consumeItemEffects`). Normaliza o que dá e acusa o resto.
    def confere_do_motor!(e, onde, categoria)
      kind = e['kind']
      if SO_NA_ARMA.include?(kind) && categoria && !%w[weapon ammunition].include?(categoria)
        @avisos << "#{onde}: só roda no ataque de uma arma (categoria weapon)."
      end
      case kind
      when 'ac_bonus', 'set_ac_base', 'attack_bonus', 'damage_bonus_flat', 'speed_bonus'
        @erros << "#{onde}: falta value (número)." unless e['value'].is_a?(Numeric)
      when 'ability_bonus', 'ability_set', 'set_ability'
        @erros << "#{onde}: falta value (número)." unless e['value'].is_a?(Numeric)
        e['ability'] = atributo!(e['ability'], "#{onde}.ability")
      when 'damage_bonus_dice'
        e['dice'] = e['dice'].to_s.delete(' ')
        @erros << "#{onde}: dice no formato 1d6." unless e['dice'] =~ /\A\d*d\d+\z/
        @erros << "#{onde}: falta damage_type (fogo, frio, radiante…)." if e['damage_type'].blank?
        @erros << "#{onde}: applies_to é weapon, spells ou both." if e['applies_to'].present? && !%w[weapon spells both].include?(e['applies_to'])
      when 'damage_type_override'
        @erros << "#{onde}: falta damage_type." if e['damage_type'].blank?
      when 'damage_dice_override'
        e['dice'] = e['dice'].to_s.delete(' ')
        @erros << "#{onde}: dice no formato 1d10." unless e['dice'] =~ /\A\d*d\d+\z/
        @avisos << "#{onde}: damage_dice_override só vale em munição ou aljava." unless categoria == 'ammunition'
      when 'heal', 'temp_hp'
        e['dice'] = e['dice'].to_s.delete(' ').presence if e.key?('dice')
        if e['dice'] && e['dice'] !~ /\A\d+d\d+(\+\d+)?\z/
          @erros << "#{onde}: dice no formato 2d4 ou 2d4+2 (o fixo negativo não roda; use flat)."
        end
        @erros << "#{onde}: falta dice ou flat." if e['dice'].blank? && !e['flat'].is_a?(Numeric)
        @avisos << "#{onde}: cura só roda em poção ou pergaminho no combate." unless %w[potion scroll].include?(categoria)
      when 'resistance', 'damage_immunity', 'damage_vulnerability'
        @erros << "#{onde}: falta damage_types (lista)." if Array(e['damage_types']).empty?
        e['damage_types'] = Array(e['damage_types']).map { |t| t.to_s.downcase } if e['damage_types']
      when 'condition_immunity'
        e['conditions'] = condicoes!(e['conditions'], onde)
      when 'save_advantage'
        @erros << "#{onde}: falta abilities (lista)." if Array(e['abilities']).empty?
        e['abilities'] = Array(e['abilities']).map { |a| atributo!(a, "#{onde}.abilities") }
      when 'skill_advantage'
        @erros << "#{onde}: falta skills (lista)." if Array(e['skills']).empty?
        e['skills'] = Array(e['skills']).map do |s|
          PERICIAS.find { |p| chave(p) == chave(s) } || (@erros << "#{onde}: perícia '#{s}' desconhecida (use #{PERICIAS.join(', ')})." && s)
        end
      when 'apply_condition'
        e['conditions'] = condicoes!(e['conditions'], onde)
        duracao_e_tr!(e, onde)
      when 'target_vulnerability'
        @erros << "#{onde}: falta damage_types (lista)." if Array(e['damage_types']).empty?
        duracao_e_tr!(e, onde)
      when 'ignore_difficult_terrain'
        e['mode'] = e['mode'].presence || 'full'
        @erros << "#{onde}: mode é full ou partial." unless %w[full partial].include?(e['mode'])
      when 'scroll_spell', 'item_spell'
        @erros << "#{onde}: falta spell_name (o nome da magia do catálogo)." if e['spell_name'].blank?
        @erros << "#{onde}: falta spell_level (número)." if kind == 'scroll_spell' && !e['spell_level'].is_a?(Numeric)
      when 'passive_feature'
        @erros << "#{onde}: falta name e desc." if e['name'].blank? || e['desc'].blank?
      end
    end

    def atributo!(v, onde)
      ATRIBUTOS[chave(v)] || (@erros << "#{onde}: atributo '#{v}' inválido (str, dex, con, int, wis, cha)." && v)
    end

    def condicoes!(lista, onde)
      @erros << "#{onde}: falta conditions (lista)." if Array(lista).empty?
      Array(lista).map do |c|
        CONDICOES.find { |k| chave(k) == chave(c) } || (@erros << "#{onde}: condição '#{c}' desconhecida (use #{CONDICOES.join(', ')})." && c)
      end
    end

    # A duração em RODADAS (0 = até removerem) e o TR opcional que evita o efeito: { ability:, dc: }.
    def duracao_e_tr!(e, onde)
      e['turns'] = e['turns'].is_a?(Numeric) ? [e['turns'].to_i, 0].max : 0
      return unless e.key?('save')

      tr = e['save'].is_a?(Hash) ? e['save'].stringify_keys : {}
      dc = numero(tr['dc'], "#{onde}.save.dc")
      @erros << "#{onde}: save é { ability, dc }." if tr.empty? || dc.nil?
      e['save'] = { 'ability' => atributo!(tr['ability'], "#{onde}.save.ability"), 'dc' => dc&.to_i }
    end

    # ---- comum --------------------------------------------------------------------------------------------------
    def comum(c)
      nome = c['nome'].to_s.strip
      indice = EquipmentCatalog.normalize_index(c['api_index'].presence || nome)
      nome!(nome, Item.exists?(api_index: indice) || Item.where('LOWER(name) = ?', nome.downcase).exists?)
      base = c['base'].present? ? Item.where.not(kind: 'magic_item').find_by(api_index: c['base'].to_s.strip) : nil
      @erros << "base '#{c['base']}' não existe no catálogo de itens; busque com busca_no_catalogo tipo item." if c['base'].present? && !base
      kind = c['kind'].presence || base&.kind
      @erros << "kind inválido (use #{KINDS_COMUNS.join(', ')})." unless KINDS_COMUNS.include?(kind.to_s)
      props = c['props'].is_a?(Hash) ? c['props'] : {}
      props = (base&.props || {}).except('lpc_pecas', 'chibi_weapon_svg_id', 'card_icon_id', 'aliases').merge(props)
      raridade = c['raridade'].present? ? raridade(c['raridade']) : nil
      categoria = (c['categoria'].presence || base&.category).to_s.strip.downcase.presence
      case kind.to_s
      when 'weapon' then props = props_da_arma(props, categoria)
      when 'armor' then props = props_da_armadura(props, categoria)
      when 'shield' then props = props_do_escudo(props, nome)
      end
      {
        nome: nome, api_index: indice, kind: kind.to_s, categoria: categoria,
        base: base && { id: base.api_index, nome: base.name }, raridade: raridade,
        valor_po: numero(c['valor_po'], 'valor_po') || base&.value_gp&.to_f,
        peso_kg: numero(c['peso_kg'], 'peso_kg') || base&.weight_kg&.to_f,
        descricao: c['descricao'].to_s.strip, props: props
      }
    end

    # A arma comum: o combate lê `weapon_props` (`ItemWeaponPropsMapper` → `computeAttacks`). Dado "1d8", tipo de
    # dano em português SEM acento, propriedades em inglês, alcance "20/60" em pés.
    def props_da_arma(p, categoria)
      p = p.dup
      @erros << 'arma: categoria simple ou martial.' unless %w[simple martial].include?(categoria)
      p['damage_die'] = p['damage_die'].to_s.delete(' ')
      @erros << 'arma: damage_die no formato 1d8 (o dado do dano).' unless p['damage_die'] =~ DADO
      dano = DANO_DA_ARMA[chave(p['damage_type'])]
      @erros << 'arma: damage_type é cortante, perfurante ou concussao.' unless dano
      p['damage_type'] = dano || p['damage_type']
      p['type'] = p['type'].presence || 'melee'
      @erros << 'arma: type é melee ou ranged.' unless %w[melee ranged].include?(p['type'])
      p['properties'] = Array(p['properties']).map do |t|
        PROPRIEDADES_DA_ARMA[chave(t)] || (@erros << "arma: propriedade '#{t}' desconhecida (#{PROPRIEDADES_DA_ARMA.values.uniq.join(', ')})." && t)
      end.uniq
      p['hands'] = numero(p['hands'], 'arma: hands')&.to_i || (p['properties'].include?('two-handed') ? 2 : 1)
      if p['properties'].include?('versatile')
        p['versatile_die'] = p['versatile_die'].to_s.delete(' ')
        @erros << 'arma: versátil precisa de versatile_die (1d10).' unless p['versatile_die'] =~ DADO
      end
      if p['range'].is_a?(Hash)
        r = p['range'].stringify_keys
        p['range'] = [r['normal'], r['max']].compact.join('/')
      end
      if p['range'].present?
        p['range'] = p['range'].to_s.delete(' ')
        @erros << "arma: range em pés no formato \"20/60\"." unless p['range'] =~ %r{\A\d+(/\d+)?\z}
      elsif p['type'] == 'ranged' || p['properties'].include?('thrown')
        @erros << "arma: à distância ou de arremesso precisa de range (\"20/60\", em pés)."
      end
      p
    end

    # A armadura comum: a CA sai do `ac_base` + o teto de DES da categoria (leve sem teto, média 2, pesada 0).
    def props_da_armadura(p, categoria)
      p = p.dup
      unless DEX_CAP_DA_ARMADURA.key?(categoria)
        @erros << 'armadura: categoria light, medium ou heavy.'
        return p
      end
      p['ac_base'] = numero(p['ac_base'] || p['base'], 'armadura: ac_base')&.to_i
      @erros << 'armadura: falta ac_base (a CA da armadura, ex.: 14).' unless p['ac_base']&.between?(10, 20)
      p.delete('base')
      p['dex_cap'] = DEX_CAP_DA_ARMADURA[categoria]
      p['armor_cat'] = categoria
      p['str_req'] = numero(p['str_req'], 'armadura: str_req')&.to_i if p.key?('str_req')
      p['stealth_dis'] = ActiveModel::Type::Boolean.new.cast(p['stealth_dis']) || false
      p
    end

    # O escudo: o bônus de CA em `ac_base` (+2 no livro); o combate o acha pelo nome.
    def props_do_escudo(p, nome)
      p = p.dup
      @erros << "escudo: o nome precisa ter a palavra 'Escudo' (o combate o acha pelo nome)." if nome !~ /escudo/i
      bonus = numero(p['ac_base'] || p['ac_bonus'], 'escudo: ac_base')&.to_i || 2
      @erros << 'escudo: ac_base entre 1 e 5.' unless bonus.between?(1, 5)
      p.delete('ac_bonus')
      p['ac_base'] = bonus
      p['stealth_dis'] = ActiveModel::Type::Boolean.new.cast(p['stealth_dis']) || false
      p
    end
  end
end
