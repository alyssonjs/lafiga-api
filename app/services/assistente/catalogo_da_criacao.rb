# frozen_string_literal: true

module Assistente
  # As FERRAMENTAS de leitura do ZaraGod criador (C1 03/12/2026; doc `docs/assistente/zaragod-criador-E0.md`): o
  # Claude busca no catálogo do site (raça, classe, subclasse, talento, magia, item mágico, monstro, antecedente) e lê
  # as regras de um registro antes de propor. Só LEITURA: nada aqui grava. Devolve hashes simples (viram JSON no
  # `tool_result`).
  module CatalogoDaCriacao
    TIPOS = %w[raca classe subclasse talento magia item_magico monstro antecedente].freeze
    # A forja de itens (06/12/2026) também lê o catálogo de itens COMUNS (armas, armaduras, ferramentas…).
    TIPOS_DA_FORJA = %w[item item_magico magia].freeze
    TODOS_OS_TIPOS = (TIPOS + TIPOS_DA_FORJA).uniq.freeze
    LIMITE_DA_BUSCA = 20
    CONJURADOR_INTEGRAL = %w[bard cleric druid sorcerer wizard].freeze
    MEIO_CONJURADOR = %w[paladin ranger].freeze
    PREPARA_MAGIAS = %w[cleric druid paladin wizard].freeze

    module_function

    def busca(tipo, termo)
      tipo = tipo.to_s
      raise ArgumentError, "tipo inválido: #{tipo} (use #{TIPOS.join(', ')})" unless TODOS_OS_TIPOS.include?(tipo)

      escopo = escopo_de(tipo)
      t = termo.to_s.strip
      if t.present?
        like = "%#{ActiveRecord::Base.sanitize_sql_like(t)}%"
        coluna_id = tipo == 'item_magico' || tipo == 'monstro' ? 'slug' : 'api_index'
        tabela = escopo.klass.table_name
        escopo = escopo.where("#{tabela}.name ILIKE :t OR #{tabela}.#{coluna_id} ILIKE :t", t: like)
      end
      escopo.order(:name).limit(LIMITE_DA_BUSCA).map { |r| resumo(tipo, r) }
    end

    def detalhe(tipo, id)
      tipo = tipo.to_s
      raise ArgumentError, "tipo inválido: #{tipo}" unless TODOS_OS_TIPOS.include?(tipo)

      registro = acha(tipo, id)
      return { erro: "#{tipo} '#{id}' não existe no catálogo. Use busca_no_catalogo." } unless registro

      case tipo
      when 'classe' then detalhe_da_classe(registro)
      when 'raca' then detalhe_da_raca(registro)
      when 'magia'
        resumo(tipo, registro).merge(
          classes: Spell.klass_api_indexes_by_spell_id([registro.id])[registro.id] || [],
          descricao: registro.try(:desc).to_s.first(600)
        )
      when 'talento'
        resumo(tipo, registro).merge(
          pre_requisitos: registro.try(:prerequisites),
          descricao: [registro.try(:desc), registro.try(:description)].compact.join("\n").first(800)
        )
      when 'item_magico'
        resumo(tipo, registro).merge(
          efeitos: registro.effects, sintonizacao: registro.requires_attunement, valor_po: registro.value_gp&.to_f,
          peso_kg: registro.weight_kg&.to_f, cargas: registro.charges, recarga: registro.recharge,
          descricao: registro.description.to_s.first(600)
        )
      when 'item'
        resumo(tipo, registro).merge(
          valor_po: registro.value_gp&.to_f, peso_kg: registro.weight_kg&.to_f, props: registro.props,
          descricao: registro.description.to_s.first(400)
        )
      when 'monstro' then resumo(tipo, registro).merge(payload: registro.payload)
      else resumo(tipo, registro)
      end
    end

    # O registro pelo id do catálogo (api_index; slug para item e monstro). Também aceita o nome exato.
    def acha(tipo, id)
      chave = id.to_s.strip
      return nil if chave.empty?

      escopo = escopo_de(tipo)
      coluna = %w[item_magico monstro].include?(tipo) ? :slug : :api_index
      escopo.find_by(coluna => chave) || escopo.find_by('LOWER(name) = ?', chave.downcase)
    end

    def escopo_de(tipo)
      case tipo
      when 'raca' then Race.all
      when 'subraca' then SubRace.all
      when 'classe' then Klass.all
      when 'subclasse' then SubKlass.includes(:klass)
      when 'talento' then Feat.all
      when 'magia' then Spell.all
      when 'item_magico' then MagicItem.all
      when 'item' then Item.where.not(kind: 'magic_item')
      when 'monstro' then Monster.all
      when 'antecedente' then Background.all
      end
    end

    def resumo(tipo, r)
      case tipo
      when 'subclasse' then { id: r.api_index, nome: r.name, classe: r.klass&.api_index }
      when 'magia' then { id: r.api_index, nome: r.name, nivel: r.level.to_i, escola: r.try(:school) }
      when 'item_magico'
        { id: r.slug, nome: r.name, raridade: r.rarity, categoria: r.category, sub_categoria: r.sub_category }
      when 'item' then { id: r.api_index, nome: r.name, kind: r.kind, categoria: r.category }
      when 'monstro' then { id: r.slug, nome: r.name, nd: r.try(:cr), tipo: r.try(:monster_type) || r.payload&.dig('type') }
      else { id: r.api_index, nome: r.name }
      end
    end

    # As regras da classe que a ficha precisa: perícias, subclasses, ASI, escolhas obrigatórias e magia.
    def detalhe_da_classe(klass)
      regra = regra_da_classe(klass.api_index) || {}
      pericias = regra[:skill_proficiencies] || {}
      niveis = (1..20).index_with do |n|
        sc = klass.class_levels.find_by(level: n)&.spellcasting
        sc && { truques: sc.cantrips_known, magias_conhecidas: sc.spells_known, espacos: sc.spell_slots }.compact
      end.compact
      {
        id: klass.api_index, nome: klass.name, dado_de_vida: regra[:hit_die] || "d#{klass.hit_die}",
        pericias: { escolher: pericias[:choose], opcoes: pericias[:options] },
        subclasse: {
          no_nivel: regra.dig(:subclass, :choose_level),
          opcoes: SubKlass.where(klass_id: klass.id).order(:name).map { |s| { id: s.api_index, nome: s.name } }
        },
        niveis_de_asi: niveis_de_asi(klass.api_index),
        escolhas_obrigatorias_por_nivel: regra[:required_choices_at_level] || {},
        magia: tipo_de_conjurador(klass.api_index) && {
          tipo: tipo_de_conjurador(klass.api_index),
          prepara: PREPARA_MAGIAS.include?(klass.api_index),
          por_nivel: niveis
        }
      }
    end

    def detalhe_da_raca(race)
      regra = begin
        RaceRules.find(RaceRules.normalize_race_key(race.api_index))
      rescue StandardError
        nil
      end
      {
        id: race.api_index, nome: race.name,
        sub_racas: SubRace.where(race_id: race.id).order(:name).map { |s| { id: s.api_index, nome: s.name } },
        atributos: (RaceRules.apply(race_id: race.api_index, subrace_id: nil)[:ability] rescue nil),
        sub_racas_atributos: Array(regra && regra[:subraces]).to_h.transform_values { |v| v[:ability] rescue nil }
      }
    end

    def regra_da_classe(api_index)
      ClassRules::CLASS_RULES[api_index.to_s.to_sym] || ClassRules::CLASS_RULES[api_index.to_s]
    end

    def niveis_de_asi(api_index)
      asi = regra_da_classe(api_index)&.dig(:feature_rules, :ability_score_improvement) || {}
      Array(asi[:levels] || asi['levels'] || [4, 8, 12, 16, 19]).map(&:to_i)
    end

    def tipo_de_conjurador(api_index)
      return 'integral' if CONJURADOR_INTEGRAL.include?(api_index)
      return 'meio' if MEIO_CONJURADOR.include?(api_index)
      return 'pacto' if api_index == 'warlock'

      nil
    end

    # O maior círculo de magia da classe no nível (as regras do PHB, as mesmas do fallback do `SpellRules.gate_for`).
    def circulo_maximo(api_index, nivel)
      case tipo_de_conjurador(api_index)
      when 'integral' then [[(nivel + 1) / 2, 9].min, 1].max
      when 'meio' then [nivel / 2, 5].min
      when 'pacto'
        tabela = ClassRules::CLASS_RULES[:warlock]&.dig(:feature_rules, :pact_magic, :slot_level_by_level)
        v = tabela.is_a?(Hash) ? (tabela[nivel] || tabela[nivel.to_s]).to_i : 0
        v.positive? ? v : [[(nivel + 1) / 2, 5].min, 1].max
      else 0
      end
    end
  end
end
