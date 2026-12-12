# frozen_string_literal: true

module Regras
  # O RETRATO de um combatente da mesa para o núcleo das regras (o `Ficha` do `esquema.ts`, doc 56), montado pelo
  # SERVIDOR a partir do banco: o cliente não diz os PV, a CA, os TR nem as defesas do alvo.
  #
  # - `completa: true` (o conjurador e os alvos): os modificadores, a proficiência, os TR proficientes, a CD e o ataque
  #   de magia (do summary da ficha, para o PC; das colunas do `combat_npc`, para o NPC) e as defesas
  #   (`DamageMitigationRules.collect_defenses`, a mesma fonte do dano tipado).
  # - `completa: false` (o resto da cena): só o que a concentração precisa (os status e a concentração), sem o summary.
  #
  # Os status do núcleo moram no `turn_state['nucleoStatus']` (a lista `StatusAtivo` do núcleo) e o id do retrato é o
  # id do combatente.
  module FichaDoCombatente
    module_function

    ATRIBUTOS = { 'str' => 'for', 'dex' => 'des', 'con' => 'con', 'int' => 'int', 'wis' => 'sab', 'cha' => 'car' }.freeze
    CHAVE_DOS_STATUS = 'nucleoStatus'

    def de(combatente, completa: true)
      base = {
        'id' => combatente.id.to_s,
        'nome' => combatente.name,
        'lado' => lado(combatente),
        'pv' => combatente.hp_current.to_i,
        'pvMax' => combatente.hp_max.to_i,
        'pvTemp' => combatente.temp_hp.to_i,
        'ca' => combatente.ac.to_i,
        'condicoes' => condicoes(combatente),
        'status' => status(combatente),
        'concentracao' => combatente.is_concentrating ? { 'magia' => combatente.concentration_spell.to_s } : nil,
      }
      return base unless completa

      base.merge(defesas(combatente)).merge(numeros(combatente.combatable))
    end

    def status(combatente)
      Array(Hash(combatente.turn_state)[CHAVE_DOS_STATUS]).select { |s| s.is_a?(Hash) && s['id'].present? }
    end

    def lado(combatente)
      alvo = combatente.combatable
      return 'herois' if alvo.is_a?(Character)
      return 'herois' if alvo.respond_to?(:owner_character_id) && alvo.owner_character_id.present?

      'monstros'
    end

    def condicoes(combatente)
      Array(combatente.conditions).filter_map do |c|
        bruto = c.is_a?(Hash) ? (c['id'] || c['name'] || c['key']) : c
        bruto.to_s.strip.downcase.presence
      end
    end

    def defesas(combatente)
      d = ::Combat::DamageMitigationRules.collect_defenses(combatente, force_summary: true)
      { 'resistencias' => Array(d[:resistances]), 'imunidades' => Array(d[:immunities]), 'vulnerabilidades' => Array(d[:vulnerabilities]) }
    rescue StandardError => e
      Rails.logger.warn("Regras::FichaDoCombatente: defesas de #{combatente.id} falharam: #{e.class}: #{e.message}")
      {}
    end

    def numeros(alvo)
      case alvo
      when CombatNpc then do_npc(alvo)
      when Character then do_pc(alvo)
      else {}
      end
    end

    def mod(valor)
      ((valor.to_i - 10) / 2.0).floor
    end

    # NPC: os atributos (`stats`, chaves str/dex…), os TR com bônus (`saving_throws`) e a proficiência. A CD de magia do
    # NPC não tem coluna: o núcleo usa 8 + prof + o maior mod mental.
    def do_npc(npc)
      stats = Hash(npc.stats)
      mods = ATRIBUTOS.each_with_object({}) { |(en, pt), h| h[pt] = mod(stats[en]) if stats[en].present? }
      trs = ATRIBUTOS.each_with_object({}) do |(en, pt), h|
        v = Hash(npc.saving_throws)[en]
        h[pt] = v.to_s.delete('+').to_i if v.present?
      end
      mental = %w[int sab car].max_by { |a| mods[a].to_i }
      { 'mods' => mods, 'trs' => trs, 'prof' => (npc.proficiency_bonus.presence || 2).to_i, 'atributoDeConjuracao' => mental,
        'nivel' => nivel_do_nd(npc.cr) }
    end

    # O "nível" do NPC para os truques que escalam (doc 56 §11): o ND, arredondado, no mínimo 1 ("1/2" → 1).
    def nivel_do_nd(cr)
      texto = cr.to_s.strip
      return 1 if texto.empty?

      num, den = texto.split('/', 2).map(&:to_f)
      valor = den.to_f.positive? ? num / den : num.to_f
      [valor.round, 1].max
    end

    # PC: o summary da ficha (a fonte única da tela): os mods, a proficiência, os TR proficientes e a conjuração.
    def do_pc(personagem)
      sheet = personagem.respond_to?(:sheet) ? personagem.sheet : nil
      return {} unless sheet&.id

      cmd = ::CharacterSheetSummaryService.call(sheet_id: sheet.id, sync: false)
      return {} unless cmd&.success?

      s = cmd.result || {}
      mods_brutos = Hash(s.dig(:abilities, :mods))
      mods = ATRIBUTOS.each_with_object({}) do |(en, pt), h|
        v = mods_brutos[en.to_sym] || mods_brutos[en]
        h[pt] = v.to_i unless v.nil?
      end
      conj = s[:conjuration].is_a?(Hash) ? s[:conjuration] : {}
      atributo = ATRIBUTOS[conj[:ability].to_s.downcase]
      {
        'mods' => mods,
        'prof' => s[:prof_bonus].to_i,
        'proficienteEmTr' => Array(s[:saving_throws]).filter_map { |a| ATRIBUTOS[a.to_s.downcase] },
        'atributoDeConjuracao' => atributo,
        'cd' => conj[:spell_save_dc].presence&.to_i,
        'ataqueMagico' => conj[:spell_attack_bonus].presence&.to_i,
        # doc 56 §11: o nível total do personagem (os truques escalam por ele: 5, 11, 17)
        'nivel' => ::CharacterRules.total_level(sheet).to_i.nonzero?,
      }.compact
    rescue StandardError => e
      Rails.logger.warn("Regras::FichaDoCombatente: summary de #{personagem.id} falhou: #{e.class}: #{e.message}")
      {}
    end
  end
end
