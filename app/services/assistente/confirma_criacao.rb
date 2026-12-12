# frozen_string_literal: true

module Assistente
  # O mestre CONFIRMOU a proposta do ZaraGod criador (C1 03/12/2026): revalida (a proposta volta do front) e grava
  # tudo numa transação só.
  # - itens_novos → `MagicItem` no catálogo (o mesmo das telas de itens mágicos).
  # - aliado (D1) → personagem do MESTRE pelo `CharacterProvisioningService` (o caminho do wizard), `isNPC`, os
  #   itens na bolsa (`dm_grant`) e ligado à sessão em `linked_npc_character_ids`.
  # - monstro (D2) → `Monster` homebrew no catálogo + o `CombatNpc` da sessão.
  #
  #   Assistente::ConfirmaCriacao.call(user:, schedule:, proposta:)
  #   # => { tipo:, character_id:, sheet_id:, monster_slug:, combat_npc_id:, itens_criados: [slug] }
  class ConfirmaCriacao
    class Invalida < StandardError; end

    PORTE_EM_PT = { 'tiny' => 'Miúdo', 'small' => 'Pequeno', 'medium' => 'Médio', 'large' => 'Grande',
                    'huge' => 'Enorme', 'gargantuan' => 'Imenso' }.freeze

    def self.call(**kwargs)
      new(**kwargs).call
    end

    def initialize(user:, schedule:, proposta:)
      @user = user
      @schedule = schedule
      @proposta = proposta
    end

    def call
      validacao = ValidaProposta.call(@proposta)
      raise Invalida, validacao[:erros].join(' ') if validacao[:erros].any?

      r = validacao[:resolvida]
      saida = nil
      ActiveRecord::Base.transaction do
        novos = r[:itens_novos].to_h { |i| [i[:nome].downcase, cria_item!(i)] }
        saida = r[:aliado] ? cria_aliado!(r[:aliado], novos) : cria_monstro!(r[:monstro], novos)
        saida[:itens_criados] = novos.values.map(&:slug)
      end
      depois_de_gravar!(saida)
      saida
    end

    private

    def cria_item!(i)
      MagicItem.create!(
        name: i[:nome], rarity: i[:raridade], category: i[:categoria], sub_category: i[:sub_categoria],
        description: i[:descricao], requires_attunement: i[:sintonizacao], effects: i[:efeitos],
        source: 'ZaraGod', tags: %w[magico zaragod]
      )
    end

    def item_de(ref, novos)
      ref[:novo] ? novos[ref[:novo].downcase] : MagicItem.find_by(slug: ref[:slug])
    end

    def cria_aliado!(a, novos)
      svc = CharacterProvisioningService.call(user: @user, actor_user: @user, payload: PayloadDoWizard.monta(a))
      raise Invalida, svc.errors.full_messages.join('; ') unless svc.success?

      char = svc.result[:character]
      sheet = char.sheet
      a[:itens].each do |ref|
        mi = item_de(ref, novos)
        next unless mi && sheet

        SheetItem.create!(
          sheet_id: sheet.id, item_index: mi.slug, item_name: mi.name, category: mi.category, quantity: 1,
          equipped: false, source: 'dm_grant', props_json: { magical: true, rarity: mi.rarity }.compact
        )
      end
      if Schedule.supports_linked_npc_sheet_ids?
        @schedule.update!(Schedule::LINKED_NPC_CHARACTER_IDS_COL => (@schedule.linked_npc_sheet_ids_normalized + [char.id]).uniq)
      end
      { tipo: 'aliado', character_id: char.id, sheet_id: sheet&.id }
    end

    def cria_monstro!(m, novos)
      itens = Array(m['itens']).filter_map { |ref| item_de(ref, novos) }
      monstro = Monster.create!(
        name: m['nome'], slug: slug_livre(m['nome']), size: PORTE_EM_PT[porte(m)] || m['tamanho'],
        monster_type: m['tipo'].presence, alignment: m['alinhamento'].presence, cr: m['nd'].to_s,
        ac: m['ca'].to_i, hp: m['pv'].to_i, source: 'homebrew', payload: payload_do_monstro(m, itens)
      )
      npc = @schedule.combat_npcs.create!(
        name: monstro.name, hp_max: m['pv'].to_i, hp_current: m['pv'].to_i, ac: m['ca'].to_i,
        speed: pes(m['deslocamento']), cr: m['nd'].to_s, proficiency_bonus: bonus_de_proficiencia(m['nd']),
        stats: atributos(m), skills: (m['pericias'].is_a?(Hash) ? m['pericias'] : {}),
        resistances: Array(m['resistencias']), damage_immunities: Array(m['imunidades']),
        attacks: Array(m['acoes']).select { |x| x['dano'].present? }.map { |x| ataque(x) },
        special_actions: Array(m['acoes']).reject { |x| x['dano'].present? }.map { |x| { 'name' => x['nome'].to_s, 'description' => x['descricao'].to_s } },
        notes: notas(m, itens), monster_id: monstro.slug, token_size: Combat::SummonCompanionService::CELULAS_DO_PORTE[porte(m)]
      )
      { tipo: 'monstro', monster_slug: monstro.slug, combat_npc_id: npc.id, npc: npc }
    end

    def depois_de_gravar!(saida)
      if saida[:npc]
        Combat::Broadcaster.npc_upserted(saida.delete(:npc))
      else
        Combat::Broadcaster.session_meta_changed(@schedule)
      end
    rescue StandardError => e
      Rails.logger.warn("[assistente] criado, mas o aviso em tempo real falhou: #{e.class} #{e.message.to_s.first(200)}")
    end

    def porte(m)
      p = m['tamanho'].to_s.strip.downcase
      PORTE_EM_PT.key?(p) ? p : PORTE_EM_PT.key(m['tamanho'].to_s.strip) || 'medium'
    end

    def slug_livre(nome)
      base = I18n.transliterate(nome.to_s).downcase.gsub(/[^a-z0-9]+/, '-').gsub(/\A-|-\z/, '')
      base = 'monstro' if base.empty?
      slug = base
      n = 1
      slug = "#{base}-#{n += 1}" while Monster.exists?(slug: slug)
      slug
    end

    def atributos(m)
      (m['atributos'] || {}).to_h.stringify_keys.slice(*ValidaProposta::ATRIBUTOS).transform_values(&:to_i)
    end

    def pes(metros)
      m = metros.to_s.tr(',', '.')[/\d+(\.\d+)?/].to_f
      m.positive? ? ((m / 1.5).round * 5) : 30
    end

    def bonus_de_proficiencia(nd)
      n = Monster.cr_to_number(nd.to_s).to_f
      2 + ([n.ceil, 1].max - 1) / 4
    end

    def ataque(x)
      { 'name' => x['nome'].to_s, 'attack_bonus' => x['acerto'].to_s.delete('+'), 'damage_dice' => x['dano'].to_s,
        'damage_type' => x['tipo_de_dano'].to_s, 'range' => x['alcance'].to_s }
    end

    # O `[modelo]` no começo das notas é como o front acha o sprite do NPC (`receitaDoNpc`).
    def notas(m, itens)
      partes = Array(m['tracos']).map { |t| "#{t['nome']}: #{t['descricao']}" }
      partes << "Itens: #{itens.map(&:name).join(', ')}" if itens.any?
      texto = partes.join("\n")
      m['modelo'].present? ? "[#{m['modelo']}] #{texto}".strip : texto
    end

    # O payload do catálogo de monstros (o formato do bestiário: `Monster#to_payload`).
    def payload_do_monstro(m, itens)
      {
        'name' => m['nome'], 'size' => PORTE_EM_PT[porte(m)], 'type' => m['tipo'].presence || 'Humanoide',
        'alignment' => m['alinhamento'].to_s, 'cr' => m['nd'].to_s, 'ac' => m['ca'].to_i, 'hp' => m['pv'].to_i,
        'hitDice' => m['dado_de_vida'].to_s, 'speed' => { 'walk' => "#{m['deslocamento'].presence || 9} m" },
        'stats' => atributos(m), 'skills' => (m['pericias'].is_a?(Hash) ? m['pericias'] : {}),
        'senses' => m['sentidos'].is_a?(Hash) ? m['sentidos'] : { 'texto' => m['sentidos'].to_s },
        'languages' => Array(m['idiomas']), 'resistances' => Array(m['resistencias']),
        'immunities' => Array(m['imunidades']), 'source' => 'ZaraGod',
        'traits' => Array(m['tracos']).map { |t| { 'name' => t['nome'].to_s, 'description' => t['descricao'].to_s } },
        'actions' => Array(m['acoes']).map { |x| acao_do_payload(x) },
        'items' => itens.map { |i| { 'slug' => i.slug, 'name' => i.name } }
      }
    end

    def acao_do_payload(x)
      acao = { 'name' => x['nome'].to_s, 'description' => x['descricao'].to_s }
      return acao if x['dano'].blank?

      acao.merge('attack' => {
        'kind' => x['alcance'].to_s =~ /\d+\s*\/|alcance|distância/i ? 'ranged' : 'melee',
        'reach' => x['alcance'].to_s, 'toHit' => x['acerto'].to_s.delete('+').to_i,
        'damage' => { 'dice' => x['dano'].to_s, 'avg' => media(x['dano']), 'type' => x['tipo_de_dano'].to_s }
      })
    end

    def media(dado)
      md = dado.to_s.delete(' ').match(/\A(\d+)d(\d+)([+-]\d+)?\z/i)
      return nil unless md

      (md[1].to_i * (md[2].to_i + 1) / 2.0 + md[3].to_i).floor
    end
  end
end
