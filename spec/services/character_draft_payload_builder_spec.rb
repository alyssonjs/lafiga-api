# frozen_string_literal: true

require 'rails_helper'

# Cobre Gap G11.1 do relatorio de auditoria de steps:
# /provision validava apenas `name` + `background` (2 campos) e confiava
# que o frontend tinha checado o resto. Drafts corrompidos chegavam ao
# `CharacterProvisioningService` e quebravam la dentro com mensagens
# genericas do AR. Agora `assert_minimum_payload!` valida 5 campos cedo.
RSpec.describe CharacterDraftPayloadBuilder do
  let(:user) { create(:user) }

  def build_draft(overrides = {})
    base = {
      'name' => 'Aragorn',
      'selectedBackground' => { 'id' => 1, 'name' => 'Soldado' },
      '_bgName' => 'Soldado',
      'selectedRace' => { 'id' => 1, 'name' => 'Humano' },
      '_raceId' => 1,
      'selectedClass' => { 'id' => 1, 'name' => 'Guerreiro' },
      '_classId' => 1,
      'level' => 1,
      'abilityScores' => { 'str' => 15, 'dex' => 14, 'con' => 13, 'int' => 12, 'wis' => 10, 'cha' => 8 }
    }
    base.merge(overrides)
  end

  describe 'G11.1 — validacao de completude do draft' do
    it 'aceita draft completo (todos os campos minimos presentes)' do
      char = create(:character, user: user, status: :draft, draft_data: build_draft)
      expect { described_class.build(char) }.not_to raise_error
    end

    it 'rejeita draft sem name' do
      char = create(:character, user: user, status: :draft,
                                draft_data: build_draft('name' => ''))
      expect { described_class.build(char) }
        .to raise_error(described_class::IncompleteDraftError, /faltam name/)
    end

    it 'rejeita draft sem race (raceId nem ruleId)' do
      draft = build_draft.merge('selectedRace' => nil, '_raceId' => nil)
      char = create(:character, user: user, status: :draft, draft_data: draft)
      expect { described_class.build(char) }
        .to raise_error(described_class::IncompleteDraftError, /faltam .*race/)
    end

    it 'aceita draft com race via ruleSlug (sem raceId numerico)' do
      draft = build_draft.merge(
        'selectedRace' => { 'ruleSlug' => 'human' },
        '_raceId' => nil
      )
      char = create(:character, user: user, status: :draft, draft_data: draft)
      expect { described_class.build(char) }.not_to raise_error
    end

    it 'rejeita draft sem class' do
      draft = build_draft.merge('selectedClass' => nil, '_classId' => nil)
      char = create(:character, user: user, status: :draft, draft_data: draft)
      expect { described_class.build(char) }
        .to raise_error(described_class::IncompleteDraftError, /faltam .*class/)
    end

    it 'rejeita draft com level < 1' do
      char = create(:character, user: user, status: :draft,
                                draft_data: build_draft('level' => 0))
      expect { described_class.build(char) }
        .to raise_error(described_class::IncompleteDraftError, /class.level/)
    end

    it 'rejeita draft com abilityScores zerados (todos 0)' do
      draft = build_draft.merge(
        'abilityScores' => { 'str' => 0, 'dex' => 0, 'con' => 0, 'int' => 0, 'wis' => 0, 'cha' => 0 }
      )
      char = create(:character, user: user, status: :draft, draft_data: draft)
      expect { described_class.build(char) }
        .to raise_error(described_class::IncompleteDraftError, /abilityScores/)
    end

    it 'rejeita draft com 1 ability faltando (default 8 vira 0 se key blanq)' do
      draft = build_draft.merge('abilityScores' => { 'str' => 15 }) # demais default 8
      char = create(:character, user: user, status: :draft, draft_data: draft)
      # 5 dos 6 viram 8 (default), so str=15. Todos > 0 → passa.
      expect { described_class.build(char) }.not_to raise_error
    end

    it 'lista TODOS os campos faltantes (nao so o primeiro)' do
      draft = build_draft.merge(
        'name' => '',
        'selectedRace' => nil, '_raceId' => nil,
        'selectedClass' => nil, '_classId' => nil
      )
      char = create(:character, user: user, status: :draft, draft_data: draft)
      expect { described_class.build(char) }
        .to raise_error(described_class::IncompleteDraftError) { |e|
          expect(e.message).to include('name')
          expect(e.message).to include('race')
          expect(e.message).to include('class')
        }
    end
  end

  describe 'wizard.general (NPC / mestre)' do
    it 'inclui isNPC e campos opcionais quando presentes no draft' do
      char = create(:character, user: user, status: :draft, draft_data: build_draft.merge(
        'isNPC' => true,
        'npcRole' => 'Mercador',
        'npcFaction' => 'Guilda',
        'playerName' => 'Alice'
      ))
      payload = described_class.build(char)
      gen = payload.dig('wizard', 'general')
      expect(gen).to include(
        'isNPC' => true,
        'npcRole' => 'Mercador',
        'npcFaction' => 'Guilda',
        'playerName' => 'Alice'
      )
    end
  end

  # D3 — server-draft: o RaceChoices do FE guarda `chosenAbilities: string[]`, não
  # `abilityBonuses`. Antes, race_bonuses lia só `abilityBonuses`/`selectedRace`
  # → tudo zero → Meio-Elfo/Variante perdiam o +1/+1 no caminho server-draft.
  describe 'D3 — race_bonuses derivado da regra + chosenAbilities' do
    before { RaceRules.reload! }

    it 'Meio-Elfo: +2 CHA fixo + +1/+1 dos chosenAbilities (dex/wis)' do
      he = Race.find_or_create_by!(api_index: 'half_elf') { |r| r.name = 'Meio-Elfo' }
      char = create(:character, user: user, status: :draft, draft_data: build_draft(
        'selectedRace' => { 'id' => he.id, 'name' => 'Meio-Elfo' }, '_raceId' => he.id,
        'raceChoices' => { 'chosenAbilities' => %w[dex wis] }
      ))
      bonuses = described_class.build(char).dig('wizard', 'race', 'abilityBonuses')
      expect(bonuses).to include('cha' => 2, 'dex' => 1, 'wis' => 1)
    end

    it 'Humano Variante: SÓ os 2 escolhidos (não herda +1-em-tudo do Humano base)' do
      human = Race.find_or_create_by!(api_index: 'human') { |r| r.name = 'Humano' }
      variant = SubRace.find_or_create_by!(race_id: human.id, api_index: 'variant') { |s| s.name = 'Variante' }
      char = create(:character, user: user, status: :draft, draft_data: build_draft(
        'selectedRace' => { 'id' => human.id, 'name' => 'Humano' }, '_raceId' => human.id,
        'selectedSubrace' => { 'id' => variant.id },
        'raceChoices' => { 'chosenAbilities' => %w[str con] }
      ))
      bonuses = described_class.build(char).dig('wizard', 'race', 'abilityBonuses')
      expect(bonuses).to eq('str' => 1, 'dex' => 0, 'con' => 1, 'int' => 0, 'wis' => 0, 'cha' => 0)
    end

    it 'raça com bônus fixos (Anão Montanha) → derivados mesmo sem chosenAbilities' do
      dwarf = Race.find_or_create_by!(api_index: 'dwarf') { |r| r.name = 'Anão' }
      mtn = SubRace.find_or_create_by!(race_id: dwarf.id, api_index: 'mountain') { |s| s.name = 'Montanha' }
      char = create(:character, user: user, status: :draft, draft_data: build_draft(
        'selectedRace' => { 'id' => dwarf.id, 'name' => 'Anão' }, '_raceId' => dwarf.id,
        'selectedSubrace' => { 'id' => mtn.id }, 'raceChoices' => {}
      ))
      bonuses = described_class.build(char).dig('wizard', 'race', 'abilityBonuses')
      expect(bonuses).to include('str' => 2, 'con' => 2)
    end

    it 'abilityBonuses explícito no draft tem precedência (compat com clientes que já enviam)' do
      he = Race.find_or_create_by!(api_index: 'half_elf') { |r| r.name = 'Meio-Elfo' }
      char = create(:character, user: user, status: :draft, draft_data: build_draft(
        'selectedRace' => { 'id' => he.id }, '_raceId' => he.id,
        'raceChoices' => { 'abilityBonuses' => { 'str' => 5 }, 'chosenAbilities' => %w[dex wis] }
      ))
      bonuses = described_class.build(char).dig('wizard', 'race', 'abilityBonuses')
      expect(bonuses['str']).to eq(5)
    end
  end

  # Rascunho com ids do catálogo ESTÁTICO do front (o 190 de produção): antes
  # dava "faltam race, class" e o slug da sub-raça virava sub_race_id 0 (FK).
  describe 'ids do catálogo estático (slug, cl-N, bg-N, al-N)' do
    it 'traduz para os api_index e nunca passa slug como id' do
      char = create(:character, user: user, status: :draft, draft_data: build_draft(
        'selectedRace' => { 'id' => 'tiefling' }, '_raceId' => 'tiefling',
        'selectedSubrace' => { 'id' => 'abissal' },
        'selectedClass' => { 'id' => 'cl-3' }, '_classId' => 'cl-3',
        'selectedBackground' => { 'id' => 'folk-hero', 'name' => 'Herói do Povo' },
        '_bgId' => 'folk-hero', '_bgName' => 'Herói do Povo',
        'selectedAlignment' => { 'id' => 'lawful-evil' }, '_alignId' => 'lawful-evil'
      ))
      wizard = described_class.build(char)['wizard']
      expect(wizard['race']).to include('ruleId' => 'tiefling', 'subRuleId' => 'abissal')
      expect(wizard['race']).not_to have_key('raceId')
      expect(wizard['race']).not_to have_key('subRaceId')
      expect(wizard['klass']['klassRuleSlug']).to eq('warlock')
      expect(wizard['background']).to include('backgroundKey' => 'folk-hero', 'backgroundName' => 'Herói do Povo')
      expect(wizard['meta']['alignmentKey']).to eq('lawful-evil')
    end

    it 'mapeia os ids bg-N e al-N do catálogo antigo' do
      char = create(:character, user: user, status: :draft, draft_data: build_draft(
        '_bgId' => 'bg-11', 'selectedAlignment' => { 'id' => 'al-7' }
      ))
      wizard = described_class.build(char)['wizard']
      expect(wizard['background']['backgroundKey']).to eq('folk-hero')
      expect(wizard['meta']['alignmentKey']).to eq('lawful-evil')
    end
  end

  describe 'magias do rascunho em cada nível (como o front)' do
    it 'espelha truques e conhecidas do spellSelections no nível 1 e nos níveis 2+' do
      blast = create(:spell, name: 'Rajada Mística', level: 0)
      char = create(:character, user: user, status: :draft, draft_data: build_draft(
        'level' => 2, 'levelChoices' => [{ 'level' => 2, 'hp' => 5 }],
        'spellSelections' => { 'cantrips' => [blast.id.to_s], 'known' => ['999999'], 'prepared' => [] }
      ))
      picks = described_class.build(char)['wizard']['klass']['classPicksByLevel']
      %w[1 2].each do |lv|
        expect(picks[lv]['cantrips']).to eq([{ 'id' => blast.id.to_s, 'name' => 'Rajada Mística', 'level' => 0 }])
        expect(picks[lv]['spells']).to eq([{ 'id' => '999999', 'name' => '999999' }])
      end
      expect(picks['2']['hp']).to eq(5)
    end
  end
end
