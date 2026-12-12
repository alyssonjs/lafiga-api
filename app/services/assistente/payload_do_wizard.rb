# frozen_string_literal: true

module Assistente
  # Monta o payload do `CharacterProvisioningService` (o mesmo contrato do wizard do front) a partir da proposta
  # RESOLVIDA pelo `ValidaProposta`: o aliado do ZaraGod sobe pelo mesmo caminho de um personagem de jogador (C1
  # 03/12/2026). HP pela média fixa, as escolhas obrigatórias que a proposta não trouxe ficam nas primeiras opções,
  # o ASI/talento nos níveis dele e as magias na linha do nível mais alto (o serviço agrega e persiste).
  module PayloadDoWizard
    module_function

    def monta(a)
      klass = a[:klass]
      regra = a[:regra] || {}
      dado = klass.hit_die.to_i.positive? ? klass.hit_die.to_i : regra[:hit_die].to_s.delete('d').to_i
      mod_con = (a[:atributos_finais]['con'].to_i - 10).div(2)
      nivel = a[:nivel]

      linhas = (1..nivel).each_with_object({}) do |lv, h|
        die = lv == 1 ? dado : (dado / 2 + 1)
        h[lv.to_s] = { 'hp' => { 'dieResult' => die, 'total' => [die + mod_con, 1].max,
                                 'method' => lv == 1 ? 'average' : 'fixed' } }
      end
      linhas['1']['skills'] = a[:pericias] if a[:pericias].any?
      escolhas_obrigatorias!(linhas, regra, nivel, a[:escolhas])
      a[:asi].each { |asi| linhas[asi[:nivel].to_s]['asi'] = linha_do_asi(asi) }
      magias!(linhas[nivel.to_s], a)

      {
        character: { name: a[:nome], background: a[:antecedente]&.name },
        wizard: {
          meta: { name: a[:nome], alignmentKey: a[:alinhamento]&.api_index }.compact,
          general: { isNPC: true, npcRole: a[:papel].presence || 'Aliado do grupo',
                     dmNotes: a[:descricao].presence }.compact,
          race: {
            raceId: a[:raca].id, subRaceId: a[:sub_raca]&.id,
            ruleId: a[:raca].api_index, subRuleId: a[:sub_raca]&.api_index,
            attributes: a[:atributos_base].merge(a[:bonus_raciais]) { |_, b, r| b + r }.symbolize_keys,
            baseAttributes: a[:atributos_base].symbolize_keys,
            abilityBonuses: a[:bonus_raciais].symbolize_keys,
            raceChoices: { chosenLanguages: [], chosenAbilities: a[:atributos_raciais_escolhidos] }
          }.compact,
          klass: {
            klassId: klass.id, klassRuleSlug: klass.api_index, level: nivel,
            classSubclassId: a[:subklass]&.api_index,
            classSkillPicks: a[:pericias],
            classPicksByLevel: linhas
          }.compact,
          background: a[:antecedente] ? { backgroundName: a[:antecedente].name, backgroundKey: a[:antecedente].api_index } : {},
          equipment: {},
          avatar: { customization: a[:aparencia] || {} }
        }
      }
    end

    # As escolhas obrigatórias por nível (estilo de luta, invocações...): as da proposta, senão as primeiras opções.
    def escolhas_obrigatorias!(linhas, regra, nivel, da_proposta)
      (regra[:required_choices_at_level] || {}).each do |lv, rc|
        next if lv.to_i > nivel

        row = (linhas[lv.to_s] ||= {})
        rc.each do |key, c|
          cnt = c[:choose].to_i
          next if cnt <= 0 || !c[:options].is_a?(Array)

          linha = da_proposta.is_a?(Hash) && da_proposta[lv.to_s].is_a?(Hash) ? da_proposta[lv.to_s] : {}
          pedidas = Array(linha[key.to_s]) & c[:options].map(&:to_s)
          row[key.to_s] = (pedidas + (c[:options].map(&:to_s) - pedidas)).first(cnt)
        end
      end
    end

    def linha_do_asi(asi)
      if asi[:talento]
        ab = asi[:atributo_do_talento]
        { 'mode' => 'feat', 'featId' => asi[:talento].api_index, 'featAbility' => ab,
          'choices' => ab ? { 'ability' => ab } : {} }.compact
      elsif asi[:atributos].size == 1
        { 'mode' => 'plus2', 'ability1' => asi[:atributos][0] }
      else
        { 'mode' => 'plus1x2', 'ability1' => asi[:atributos][0], 'ability2' => asi[:atributos][1] }
      end
    end

    def magias!(row, a)
      paraf = ->(s) { { 'id' => s.id, 'name' => s.name, 'level' => s.level.to_i } }
      row['cantrips'] = a[:truques].map(&paraf) if a[:truques].any?
      row['spells'] = a[:magias].map(&paraf) if a[:magias].any?
    end
  end
end
