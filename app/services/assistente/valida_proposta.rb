# frozen_string_literal: true

module Assistente
  # Confere a PROPOSTA do ZaraGod criador (C1 03/12/2026; doc `docs/assistente/zaragod-criador-E0.md`) pelas regras
  # da criação de personagem: raça e sub-raça, classe e subclasse no nível dela, atributos (arranjo padrão, compra de
  # pontos ou rolagem 3..18), perícias da classe, ASI/talento nos níveis certos, magias da lista e do círculo, itens
  # do catálogo ou novos com efeitos que o motor conhece. O MONSTRO é livre (só o mínimo para entrar no combate).
  #
  #   Assistente::ValidaProposta.call(proposta) # => { erros: [], avisos: [], resolvida: { ... } }
  #
  # `resolvida` traz os registros do banco (usada por `PayloadDoWizard` e pelo confirmar). Nada é gravado aqui.
  class ValidaProposta
    ATRIBUTOS = %w[str dex con int wis cha].freeze
    ARRANJO_PADRAO = [15, 14, 13, 12, 10, 8].freeze
    CUSTO_DOS_PONTOS = { 8 => 0, 9 => 1, 10 => 2, 11 => 3, 12 => 4, 13 => 5, 14 => 7, 15 => 9 }.freeze
    EFEITOS = %w[
      ac_bonus set_ac_base attack_bonus damage_bonus_flat damage_bonus_dice weapon_is_magical resistance
      damage_immunity damage_vulnerability condition_immunity save_advantage skill_advantage ability_bonus ability_set
      set_ability speed_bonus passive_feature ignore_difficult_terrain apply_condition target_vulnerability
      damage_type_override damage_dice_override heal temp_hp
    ].freeze
    NIVEL_MAXIMO = 20

    def self.call(proposta)
      new(proposta).call
    end

    def initialize(proposta)
      p = proposta.respond_to?(:to_unsafe_h) ? proposta.to_unsafe_h : proposta
      @p = (p || {}).to_h.deep_stringify_keys
      @erros = []
      @avisos = []
      @resolvida = {}
    end

    def call
      itens_novos!
      case @p['tipo']
      when 'aliado' then aliado!(@p['aliado'] || {})
      when 'monstro' then monstro!(@p['monstro'] || {})
      else @erros << "tipo deve ser 'aliado' ou 'monstro'."
      end
      { erros: @erros, avisos: @avisos, resolvida: @resolvida }
    end

    private

    def cat(tipo, id)
      CatalogoDaCriacao.acha(tipo, id)
    end

    # ---- itens novos -------------------------------------------------------------------------------------------
    def itens_novos!
      @resolvida[:itens_novos] = Array(@p['itens_novos']).each_with_index.map do |it, i|
        nome = it['nome'].to_s.strip
        rotulo = "itens_novos[#{i}] (#{nome.presence || 'sem nome'})"
        @erros << "#{rotulo}: falta o nome." if nome.empty?
        raridade = MagicItemCatalog.normalize_rarity(it['raridade'])
        @erros << "#{rotulo}: raridade inválida (use #{MagicItemCatalog::RARITIES.join(', ')})." unless raridade
        categoria = MagicItemCatalog.normalize_category(it['categoria'])
        @erros << "#{rotulo}: categoria inválida (use #{MagicItemCatalog::CATEGORIES.join(', ')})." unless categoria
        if nome.present? && (MagicItem.exists?(slug: MagicItem.new.parameterize(nome)) ||
                             MagicItem.where('LOWER(name) = ?', nome.downcase).exists?)
          @erros << "#{rotulo}: já existe um item com esse nome no catálogo; use o existente ou outro nome."
        end
        efeitos = Array(it['efeitos']).map { |e| e.to_h.stringify_keys }
        efeitos.each do |e|
          next if ParametroDeItem.efeito_conhecido?(e['kind']) # os do motor e os parâmetros canônicos (06/12/2026)

          @erros << "#{rotulo}: efeito '#{e['kind']}' não existe. Use um destes: " \
                    "#{ParametroDeItem.kinds_conhecidos.join(', ')}; o que não couber vai como passive_feature (name, desc)."
        end
        if efeitos.any? { |e| e['kind'] == 'passive_feature' }
          @avisos << "#{nome}: a parte em passive_feature é descrita, não roda sozinha no combate."
        end
        { nome: nome, raridade: raridade, categoria: categoria, sub_categoria: it['sub_categoria'].presence,
          descricao: it['descricao'].to_s, sintonizacao: ActiveModel::Type::Boolean.new.cast(it['sintonizacao']) || false,
          efeitos: efeitos }
      end
    end

    def nomes_novos
      @resolvida[:itens_novos].map { |i| i[:nome].downcase }
    end

    def itens_da_ficha!(lista, onde)
      Array(lista).filter_map do |ref|
        ref = ref.to_s.strip
        next if ref.empty?
        next { novo: ref } if nomes_novos.include?(ref.downcase)

        item = cat('item_magico', ref)
        next { slug: item.slug, nome: item.name } if item

        @erros << "#{onde}: item '#{ref}' não existe no catálogo nem em itens_novos."
        nil
      end
    end

    # ---- aliado ------------------------------------------------------------------------------------------------
    def aliado!(a)
      @erros << 'aliado.nome é obrigatório.' if a['nome'].to_s.strip.empty?
      nivel = a['nivel'].to_i
      @erros << "aliado.nivel deve ser de 1 a #{NIVEL_MAXIMO}." unless nivel.between?(1, NIVEL_MAXIMO)
      nivel = nivel.clamp(1, NIVEL_MAXIMO)

      raca = cat('raca', a['raca'])
      @erros << "raça '#{a['raca']}' não existe (busque com busca_no_catalogo tipo raca)." unless raca
      sub = nil
      if raca
        subs = SubRace.where(race_id: raca.id)
        if a['sub_raca'].present?
          sub = subs.find_by(api_index: a['sub_raca']) || subs.find_by('LOWER(name) = ?', a['sub_raca'].to_s.downcase)
          @erros << "sub-raça '#{a['sub_raca']}' não é de #{raca.name} (opções: #{subs.pluck(:api_index).join(', ')})." unless sub
        elsif subs.exists?
          @erros << "#{raca.name} exige sub-raça (opções: #{subs.pluck(:api_index).join(', ')})."
        end
      end

      klass = cat('classe', a['classe'])
      @erros << "classe '#{a['classe']}' não existe." unless klass
      regra = klass ? (ClassRules.find(klass.api_index) || {}) : {}
      subklass = subclasse!(a, klass, regra, nivel) if klass

      bg = a['antecedente'].present? ? cat('antecedente', a['antecedente']) : nil
      @erros << "antecedente '#{a['antecedente']}' não existe." if a['antecedente'].present? && !bg
      alinhamento = a['alinhamento'].present? ? Alignment.find_by(api_index: a['alinhamento']) : nil
      @avisos << "alinhamento '#{a['alinhamento']}' não reconhecido; ficou em branco." if a['alinhamento'].present? && !alinhamento

      base = atributos_base!(a)
      bonus = bonus_raciais(raca, sub, a)
      pericias = pericias!(a, regra)
      asis = asi!(a, klass, nivel)
      finais = ATRIBUTOS.index_with { |k| base[k].to_i + bonus[k].to_i }
      asis.each do |asi|
        Array(asi[:atributos]).each { |k| finais[k] += asi[:atributos].size == 1 ? 2 : 1 }
      end
      finais.each { |k, v| @erros << "#{k.upcase} final #{v} passa de 20." if v > 20 }

      magias = magias!(a, klass, nivel, finais) if klass

      @resolvida[:aliado] = {
        nome: a['nome'].to_s.strip, nivel: nivel, raca: raca, sub_raca: sub, klass: klass, subklass: subklass,
        antecedente: bg, alinhamento: alinhamento, atributos_base: base, bonus_raciais: bonus, atributos_finais: finais,
        atributos_raciais_escolhidos: Array(a['atributos_raciais_escolhidos']).map { |x| x.to_s.upcase },
        pericias: pericias, asi: asis, truques: magias&.dig(:truques) || [], magias: magias&.dig(:magias) || [],
        escolhas: a['escolhas'].is_a?(Hash) ? a['escolhas'] : {}, regra: regra,
        itens: itens_da_ficha!(a['itens'], 'aliado.itens'),
        papel: a['papel'].to_s.first(120), descricao: a['descricao'].to_s.first(2000),
        aparencia: aparencia_do_aliado(a, raca)
      }
    end

    def subclasse!(a, klass, regra, nivel)
      no_nivel = regra.dig(:subclass, :choose_level).to_i
      no_nivel = 3 if no_nivel.zero?
      opcoes = SubKlass.where(klass_id: klass.id)
      if a['subclasse'].blank?
        @erros << "#{klass.name} nível #{nivel} exige subclasse (opções: #{opcoes.pluck(:api_index).join(', ')})." if nivel >= no_nivel
        return nil
      end
      if nivel < no_nivel
        @erros << "#{klass.name} só escolhe subclasse no nível #{no_nivel}; tire a subclasse ou suba o nível."
        return nil
      end
      sk = opcoes.find_by(api_index: a['subclasse']) || opcoes.find_by('LOWER(name) = ?', a['subclasse'].to_s.downcase)
      @erros << "subclasse '#{a['subclasse']}' não é de #{klass.name} (opções: #{opcoes.pluck(:api_index).join(', ')})." unless sk
      sk
    end

    def atributos_base!(a)
      base = (a['atributos_base'] || {}).to_h.stringify_keys.slice(*ATRIBUTOS).transform_values(&:to_i)
      unless (ATRIBUTOS - base.keys).empty?
        @erros << 'atributos_base precisa dos 6 (str dex con int wis cha), SEM o bônus racial.'
        return ATRIBUTOS.index_with { 10 }
      end
      valores = base.values
      metodo = a['metodo_atributos'].to_s
      case metodo
      when 'padrao', ''
        @erros << "atributos_base pelo arranjo padrão devem ser #{ARRANJO_PADRAO.join(', ')} (uma vez cada)." unless valores.sort.reverse == ARRANJO_PADRAO
      when 'compra'
        if valores.all? { |v| CUSTO_DOS_PONTOS.key?(v) }
          custo = valores.sum { |v| CUSTO_DOS_PONTOS[v] }
          @erros << "compra de pontos custa #{custo}; o máximo é 27." if custo > 27
        else
          @erros << 'na compra de pontos cada atributo base vai de 8 a 15.'
        end
      when 'rolagem'
        @erros << 'na rolagem cada atributo base vai de 3 a 18.' unless valores.all? { |v| v.between?(3, 18) }
        @avisos << 'atributos por rolagem (o mestre confere os valores).'
      else
        @erros << "metodo_atributos deve ser padrao, compra ou rolagem."
      end
      base
    end

    def bonus_raciais(raca, sub, a)
      return {} unless raca

      ability = RaceRules.apply(race_id: raca.api_index, subrace_id: sub&.api_index)[:ability]
      escolhidos = Array(a['atributos_raciais_escolhidos']).map { |x| x.to_s.upcase }
      RaceRules.ability_bonuses(ability, chosen_abilities: escolhidos).to_h
               .transform_keys { |k| k.to_s.downcase[0, 3] }.select { |k, _| ATRIBUTOS.include?(k) }
    rescue StandardError => e
      @avisos << "não consegui ler o bônus racial (#{e.class}); confira os atributos."
      {}
    end

    def pericias!(a, regra)
      cfg = regra[:skill_proficiencies] || {}
      opcoes = Array(cfg[:options]).map(&:to_s)
      escolher = cfg[:choose].to_i
      lista = Array(a['pericias']).map(&:to_s).uniq
      return lista if opcoes.empty?

      fora = lista - opcoes
      @erros << "perícias fora da lista da classe: #{fora.join(', ')} (opções: #{opcoes.join(', ')})." if fora.any?
      @erros << "a classe escolhe #{escolher} perícias; vieram #{lista.size}." if escolher.positive? && lista.size != escolher
      lista
    end

    def asi!(a, klass, nivel)
      return [] unless klass

      niveis = CatalogoDaCriacao.niveis_de_asi(klass.api_index).select { |n| n <= nivel }
      lista = Array(a['asi']).map { |x| x.to_h.stringify_keys }
      por_nivel = lista.group_by { |x| x['nivel'].to_i }
      fora = por_nivel.keys - niveis
      @erros << "ASI em nível sem ASI: #{fora.join(', ')} (os de #{klass.name} até o #{nivel}: #{niveis.join(', ')})." if fora.any?
      falta = niveis - por_nivel.keys
      @erros << "falta o ASI/talento dos níveis #{falta.join(', ')}." if falta.any?

      niveis.filter_map do |n|
        x = Array(por_nivel[n]).first
        next unless x

        if x['talento'].present?
          feat = cat('talento', x['talento'])
          @erros << "talento '#{x['talento']}' (nível #{n}) não existe no catálogo." unless feat
          ab = x['atributo_do_talento'].to_s.downcase.presence
          { nivel: n, talento: feat, atributo_do_talento: ab, atributos: [] }
        else
          attrs = Array(x['atributos']).map { |k| k.to_s.downcase[0, 3] }
          unless [1, 2].include?(attrs.size) && (attrs - ATRIBUTOS).empty? && attrs.uniq.size == attrs.size
            @erros << "ASI do nível #{n}: dê 'talento' ou 'atributos' com 1 (+2) ou 2 diferentes (+1 cada)."
          end
          { nivel: n, talento: nil, atributos: attrs & ATRIBUTOS }
        end
      end
    end

    def magias!(a, klass, nivel, finais)
      truques_ids = Array(a['truques']).map(&:to_s)
      magias_ids = Array(a['magias']).map(&:to_s)
      tipo = CatalogoDaCriacao.tipo_de_conjurador(klass.api_index)
      if tipo.nil?
        @avisos << "#{klass.name} não conjura pela classe; truques e magias foram ignorados." if (truques_ids + magias_ids).any?
        return { truques: [], magias: [] }
      end

      truques = truques_ids.filter_map { |id| cat('magia', id) || (@erros << "magia '#{id}' não existe." && nil) }
      magias = magias_ids.filter_map { |id| cat('magia', id) || (@erros << "magia '#{id}' não existe." && nil) }
      truques.reject { |s| s.level.to_i.zero? }.each { |s| @erros << "#{s.name} não é truque (círculo #{s.level})." }
      circulo = CatalogoDaCriacao.circulo_maximo(klass.api_index, nivel)
      magias.each do |s|
        @erros << "#{s.name} é truque; vá em truques." if s.level.to_i.zero?
        @erros << "#{s.name} é de círculo #{s.level}; #{klass.name} nível #{nivel} chega ao #{circulo}." if s.level.to_i > circulo
      end
      listas = Spell.klass_api_indexes_by_spell_id((truques + magias).map(&:id))
      (truques + magias).each do |s|
        next if Array(listas[s.id]).include?(klass.api_index)

        @erros << "#{s.name} não está na lista de magias de #{klass.name}."
      end

      sc = klass.class_levels.find_by(level: nivel)&.spellcasting
      if sc&.cantrips_known.to_i.positive? && truques.size > sc.cantrips_known.to_i
        @erros << "#{klass.name} nível #{nivel} conhece #{sc.cantrips_known} truques; vieram #{truques.size}."
      end
      limite = limite_de_magias(klass.api_index, nivel, sc, finais)
      @erros << "#{klass.name} nível #{nivel} tem até #{limite} magias; vieram #{magias.size}." if limite && magias.size > limite
      { truques: truques, magias: magias }
    end

    MOD_DE_CONJURACAO = { 'cleric' => 'wis', 'druid' => 'wis', 'paladin' => 'cha', 'wizard' => 'int' }.freeze

    def limite_de_magias(api_index, nivel, sc, finais)
      return 6 + 2 * (nivel - 1) if api_index == 'wizard'

      if CatalogoDaCriacao::PREPARA_MAGIAS.include?(api_index)
        mod = (finais[MOD_DE_CONJURACAO[api_index]].to_i - 10).div(2)
        return [1, mod + (api_index == 'paladin' ? nivel / 2 : nivel)].max
      end
      sc&.spells_known.to_i.positive? ? sc.spells_known.to_i : nil
    end

    # ---- monstro (livre) ---------------------------------------------------------------------------------------
    def monstro!(m)
      @erros << 'monstro.nome é obrigatório.' if m['nome'].to_s.strip.empty?
      @erros << 'monstro.ca deve ser maior que 0.' unless m['ca'].to_i.positive?
      @erros << 'monstro.pv deve ser maior que 0.' unless m['pv'].to_i.positive?
      @erros << 'monstro.nd é obrigatório (ex.: 1/4, 1, 5).' if m['nd'].to_s.strip.empty?
      attrs = (m['atributos'] || {}).to_h.stringify_keys
      ATRIBUTOS.each do |k|
        @erros << "monstro.atributos.#{k} deve ir de 1 a 30." unless attrs[k].to_i.between?(1, 30)
      end
      Array(m['acoes']).each_with_index do |acao, i|
        @erros << "monstro.acoes[#{i}] sem nome." if acao.to_h['nome'].to_s.strip.empty?
      end
      if m['nome'].present? && Monster.exists?(slug: m['nome'].to_s.parameterize)
        @avisos << "já existe um monstro '#{m['nome']}' no catálogo; o novo ganha outro slug."
      end
      modelo, avisos = AparenciaLpc.do_monstro(m['aparencia'])
      @avisos.concat(avisos)
      @resolvida[:monstro] = m.except('aparencia').merge('itens' => itens_da_ficha!(m['itens'], 'monstro.itens'), 'modelo' => modelo)
    end

    # A aparência no LPC (o Zaragod sugere; o que fugir da lista cai no padrão, com aviso).
    def aparencia_do_aliado(a, raca)
      custom, avisos = AparenciaLpc.do_aliado(a['aparencia'], raca&.api_index.presence || raca&.name)
      @avisos.concat(avisos)
      custom
    end
  end
end
