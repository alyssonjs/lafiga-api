# frozen_string_literal: true

require 'rails_helper'

# O Patrulheiro na caça (doc 52 C5): a leitura da ficha (a 86 do dev: nível 9, SAB 17, Sobrevivência pelo antecedente,
# Floresta/Pântano/Subterrâneo, Bestas, 3 magias da caça) e a autorização (dono ou DM).
RSpec.describe Sobreviventes::Patrulheiro do
  let(:dono) { create(:user) }
  let(:ficha) do
    sheet = create(:sheet, character: create(:character, user: dono), current_level: 9, wis: 17, metadata: {
                     'background_proficiencies' => %w[Atletismo Sobrevivência],
                     'class_choices' => { 'per_level' => {
                       '1' => { 'natural_explorer' => ['Floresta'], 'favored_terrain' => ['Pântano'], 'favored_enemy' => ['Bestas'] },
                       '6' => { 'natural_explorer' => ['Subterrâneo'], 'favored_enemy' => ['Monstruosidades'] }
                     } }
                   }, class_summary: { 'skills' => ['Intuição'] })
    klass = create(:sheet_klass, sheet: sheet, level: 9)
    # a Marca (163), os Passos (214) e a Amizade (6); NÃO conhece Falar (272) nem Localizar (182)
    [163, 214, 6].each { |id| create(:sheet_known_spell, sheet_klass: klass, spell: Spell.find_by(id: id) || create(:spell, id: id)) }
    sheet
  end

  describe '.le' do
    it 'lê o SAB, o PB, a perícia, os terrenos (sem acento) e as magias conhecidas' do
      lido = described_class.le(ficha, com_magias: true)
      expect(lido).to include('nivel' => 9, 'mod_sab' => 3, 'proficiencia' => 4, 'sobrevivencia' => true, 'bestas' => true,
                              'cd_magia' => 15)
      # pântano e subterrâneo não têm zona no vale: só a floresta vale
      expect(lido['terrenos']).to eq(['floresta'])
      expect(lido['zonas']).to eq(%w[mata mataFechada])
      expect(lido['magias']).to match_array(%w[marca passos amizade])
      expect(described_class.le(ficha)).not_to have_key('magias')
    end

    it 'sem a perícia, sem terreno e sem inimigo, o resto fica falso e vazio' do
      nua = create(:sheet, character: create(:character, user: dono), current_level: 1, wis: 8, metadata: {})
      expect(described_class.le(nua, com_magias: true)).to include('sobrevivencia' => false, 'bestas' => false, 'terrenos' => [], 'zonas' => [],
                                                 'magias' => [], 'mod_sab' => -1, 'proficiencia' => 2)
    end
  end

  describe 'regras puras' do
    it 'o terreno favorito vale pela zona; a vantagem vem das bestas ou da Marca no bicho marcado' do
      lido = described_class.le(ficha)
      expect(described_class.no_terreno?(lido, 'mata')).to be(true)
      expect(described_class.no_terreno?(lido, 'serra')).to be(false)
      expect(described_class.no_terreno?(nil, 'mata')).to be(false)
      expect(described_class.vantagem_no_rastro?(lido, {})).to be(true)
      sem_bestas = lido.merge('bestas' => false)
      expect(described_class.vantagem_no_rastro?(sem_bestas, {})).to be(false)
      marca = { 'marca' => { 'alvo' => 'bicho-cervo-1', 'especie' => 'cervo', 'territorio' => [2, 3] } }
      # a Marca vale para o ALVO (ou o território dele), não para a espécie
      expect(described_class.vantagem_no_rastro?(sem_bestas, marca, alvo: 'bicho-cervo-1')).to be(true)
      expect(described_class.vantagem_no_rastro?(sem_bestas, marca, alvo: 'bicho-cervo-2')).to be(false)
      expect(described_class.vantagem_no_rastro?(sem_bestas, marca, especie: 'cervo', territorio: [2, 3])).to be(true)
      expect(described_class.vantagem_no_rastro?(sem_bestas, marca, especie: 'cervo', territorio: [9, 9])).to be(false)
      expect(described_class.vantagem_no_rastro?(sem_bestas, marca, especie: 'lobo', territorio: [2, 3])).to be(false)
    end
  end

  describe '.conhecidas' do
    it 'segue a MESMA fonte da ficha: a linha velha sem fonte e fora das `spell_selections` não conta' do
      resumo = { known_by_level: { 1 => [{ id: 163 }], 2 => [{ id: 214 }] }, prepared_by_level: { 1 => [{ id: 272 }] } }
      allow_any_instance_of(KnownSpellsAggregator).to receive(:call).and_return(resumo)
      expect(described_class.conhecidas(ficha)).to match_array(%w[marca passos falar])
    end
  end

  describe '.ficha!' do
    it 'devolve a ficha do dono e do DM, e recusa a de outra conta' do
      expect(described_class.ficha!(dono, ficha.id)).to eq(ficha)
      dm = create(:user, role: Role.find_or_create_by!(name: 'DM') { |r| r.permissions = [] })
      expect(described_class.ficha!(dm, ficha.id)).to eq(ficha)
      expect { described_class.ficha!(create(:user), ficha.id) }
        .to raise_error(described_class::FichaNaoAchada, 'ficha não encontrada')
      expect { described_class.ficha!(dono, 0) }.to raise_error(described_class::FichaNaoAchada)
    end
  end
  # (C6.4) a ficha é de UM sobrevivente por vez: a 2ª amarra noutro é recusada até o descanso longo daquele
  describe '.amarra!' do
    let(:ana) { create(:sobrevivente, user: dono) }
    let(:bia) { create(:sobrevivente, user: dono, nome: 'Bia') }

    it 'recusa a mesma ficha num 2º sobrevivente e solta quando o 1º descansa' do
      described_class.amarra!(ana, ficha)
      expect { described_class.amarra!(bia, ficha) }
        .to raise_error(Sobreviventes::Caca::Recusa, /já conjura por outro sobrevivente \(Ana\); solta no descanso longo dele/)
      expect(bia.reload.tutorial.to_h).not_to include('ficha_da_caca')
      Sobreviventes::MagiaDaCaca.recarga_do_descanso!(ana.reload)
      expect(described_class.amarra!(bia, ficha)).to eq(ficha)
      expect(bia.reload.tutorial['ficha_da_caca']).to eq(ficha.id)
    end

    it 'amarrar de novo no mesmo sobrevivente não é recusa' do
      described_class.amarra!(ana, ficha)
      expect { described_class.amarra!(ana.reload, ficha) }.not_to raise_error
    end
  end
end
