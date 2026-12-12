require 'rails_helper'

RSpec.describe 'RaceRules YAML integration' do
  it 'maps hill_dwarf api_index to YAML hill subrace (Robustez Anã / hp_per_level)' do
    applied = RaceRules.apply(race_id: 'dwarf', subrace_id: 'hill_dwarf', choices: {})
    keys = Array(applied[:traits]).map { |t| t[:key] }
    expect(keys).to include('dwarven_toughness')
  end

  it 'maps anao_da_colina (slug do nome PT) para hill' do
    applied = RaceRules.apply(race_id: 'dwarf', subrace_id: 'anao_da_colina', choices: {})
    keys = Array(applied[:traits]).map { |t| t[:key] }
    expect(keys).to include('dwarven_toughness')
  end

  it 'normaliza race_id anao para dwarf ao aplicar sub-raça' do
    applied = RaceRules.apply(race_id: 'anao', subrace_id: 'colina', choices: {})
    keys = Array(applied[:traits]).map { |t| t[:key] }
    expect(keys).to include('dwarven_toughness')
  end

  it 'applies Aarakocra subrace Falconicos with flight traits' do
    sel = { race_id: 'aarakocra', subrace_id: 'falconicos', choices: {} }
    applied = RaceRules.apply(sel)
    keys = Array(applied[:traits]).map { |t| t[:key] }
    expect(keys).to include('flight_15m_no_med_heavy')
    expect(keys).to include('flight_medium_ok')
  end

  it 'applies Centaur base traits' do
    sel = { race_id: 'centaur', subrace_id: nil, choices: {} }
    applied = RaceRules.apply(sel)
    keys = Array(applied[:traits]).map { |t| t[:key] }
    expect(keys).to include('centaur_charge')
    expect(keys).to include('hooves_1d6_strike')
    expect(keys).to include('equine_build')
  end

  it 'applies Tiefling Infernal lineage traits' do
    sel = { race_id: 'tiefling', subrace_id: 'infernal', choices: {} }
    applied = RaceRules.apply(sel)
    keys = Array(applied[:traits]).map { |t| t[:key] }
    # Base trait
    expect(keys).to include('thaumaturgy_cantrip')
    # Infernal lineage
    expect(keys).to include('legacy_resistance_fire')
    expect(keys).to include('infernal_legacy_variant')
  end

  it 'applies Tabaxi base traits, proficiencies, and extra language choice' do
    RaceRules.reload!

    sel = { race_id: 'tabaxi', subrace_id: nil, choices: { extraLanguages: ['Élfico'] } }
    applied = RaceRules.apply(sel)
    keys = Array(applied[:traits]).map { |t| t[:key] }

    expect(applied[:ability][:increases]).to include({ ability: 'DEX', amount: 2 })
    expect(applied[:ability][:increases]).to include({ ability: 'CHA', amount: 1 })
    expect(applied[:speed]).to eq(30)
    # `applied[:darkvision]` é o alcance em ft (RaceRules.darkvision_from); o
    # `{range: N}` fica só no YAML.
    expect(applied[:darkvision]).to eq(60)
    expect(applied[:languages]).to include('Comum', 'Élfico')
    expect(applied.dig(:proficiencies, :skills, :fixed)).to contain_exactly('Percepção', 'Furtividade')
    expect(keys).to include('darkvision', 'feline_agility', 'cat_claws_1d4_slashing', 'cats_talent')
  end

  it 'exposes every standard and exotic extra language without known racial languages' do
    expected = [
      'Anão', 'Élfico', 'Gigante', 'Gnômico', 'Goblin', 'Halfling', 'Orc',
      'Abissal', 'Celestial', 'Dialeto Subterrâneo', 'Dracônico', 'Infernal',
      'Primordial', 'Silvestre', 'Subcomum'
    ]

    human = RaceRules.apply(race_id: 'human', subrace_id: 'variant', choices: {})
    high_elf = RaceRules.apply(race_id: 'elf', subrace_id: 'high', choices: {})

    expect(human.dig(:language_choices_required, :options)).to eq(expected)
    expect(high_elf.dig(:language_choices_required, :options)).to eq(expected - ['Élfico'])
  end
end
