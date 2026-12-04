# frozen_string_literal: true

module Assistente
  # Confere a PROPOSTA da forja do ZaraGod (06/12/2026): um item MÁGICO (`MagicItem`, os efeitos do motor ou os
  # parâmetros canônicos) ou um item COMUM (`Item` do compêndio: arma, armadura, ferramenta…, opcionalmente a partir
  # de um item BASE do catálogo, de quem herda as `props`). Nada é gravado aqui.
  #
  #   Assistente::ValidaItem.call(proposta) # => { erros: [], avisos: [], resolvida: { tipo:, magico: | comum: } }
  class ValidaItem
    KINDS_COMUNS = %w[weapon armor shield gear tool consumable ammunition book material treasure].freeze
    NUMEROS_DO_EFEITO = %w[value flat spell_level save_dc charge_cost].freeze
    LISTAS_DO_EFEITO = %w[damage_types conditions abilities skills].freeze
    RARIDADES_PT = { 'comum' => 'common', 'incomum' => 'uncommon', 'raro' => 'rare', 'rara' => 'rare',
                     'muito raro' => 'very-rare', 'muito rara' => 'very-rare', 'lendario' => 'legendary',
                     'lendaria' => 'legendary', 'lendário' => 'legendary', 'lendária' => 'legendary',
                     'artefato' => 'artifact' }.freeze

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
      {
        nome: nome, raridade: raridade, categoria: categoria, sub_categoria: base_do_magico(categoria, m['sub_categoria']),
        maravilhoso: ActiveModel::Type::Boolean.new.cast(m['maravilhoso']) || false,
        sintonizacao: ActiveModel::Type::Boolean.new.cast(m['sintonizacao']) || false,
        nota_de_sintonizacao: m['nota_de_sintonizacao'].presence,
        valor_po: numero(m['valor_po'], 'valor_po'), peso_kg: numero(m['peso_kg'], 'peso_kg'),
        cargas: numero(m['cargas'], 'cargas')&.to_i, recarga: m['recarga'].presence,
        amaldicoado: ActiveModel::Type::Boolean.new.cast(m['amaldicoado']) || false, maldicao: m['maldicao'].presence,
        descricao: m['descricao'].to_s.strip, efeitos: efeitos(Array(m['efeitos']))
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
        @avisos << 'sem a arma ou armadura base (sub_categoria): o item não herda dano nem CA.'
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

    def efeitos(lista)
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
        # O parâmetro da mesa leva o nome e o que faz, para a ficha e o compêndio mostrarem sem o motor.
        parametro ? { 'name' => parametro.nome, 'desc' => parametro.descricao }.merge(e.slice(*ParametroDeItem::CAMPOS)).merge('kind' => kind) : e
      end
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
      {
        nome: nome, api_index: indice, kind: kind.to_s, categoria: c['categoria'].presence || base&.category,
        base: base && { id: base.api_index, nome: base.name }, raridade: raridade,
        valor_po: numero(c['valor_po'], 'valor_po') || base&.value_gp&.to_f,
        peso_kg: numero(c['peso_kg'], 'peso_kg') || base&.weight_kg&.to_f,
        descricao: c['descricao'].to_s.strip, props: props
      }
    end
  end
end
