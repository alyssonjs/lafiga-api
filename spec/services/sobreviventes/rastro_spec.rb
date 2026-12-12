# frozen_string_literal: true

require 'rails_helper'

# O rastro da caça (doc 52 C2): os casos do `config/mundo/caca_casos.json`, os mesmos do front.
RSpec.describe Sobreviventes::Rastro do
  casos = JSON.parse(Rails.root.join('config/mundo/caca_casos.json').read)

  it 'a trilha sai igual à do front: o total, as 5 primeiras e as 5 últimas' do
    casos.fetch('trilha').each do |c|
      e = c['entrada']
      t = described_class.trilha(e['especie'], e['gx'], e['gy'], e['semente'], e['minuto'], e['horas'])
      expect(t.size).to eq(c['espera']['total']), c['nome']
      expect(t.first(5)).to eq(c['espera']['primeiras']), c['nome']
      expect(t.last(5)).to eq(c['espera']['ultimas']), c['nome']
    end
  end

  it 'a CD pelo chão, a idade, o sangue, o clima, a folha seca e a noite (a neve apaga a pegada de antes)' do
    casos.fetch('rastro').each do |c|
      expect(described_class.cd(**c['entrada'].transform_keys(&:to_sym))).to eq(c['espera']), c['nome']
    end
    expect(described_class.classe_do_chao('agua_funda')).to be_nil
  end

  it 'a trilha volta ao abrigo e o bicho que hiberna não deixa pegada' do
    abrigo = Sobreviventes::PopulacaoDaFauna.candidato('cervo', 3, 4, 1)
    t = described_class.trilha('cervo', 3, 4, 1, (150 * 1440) + (20 * 60), 96)
    expect(t.map { |p| [p['col'], p['lin']] }).to include(abrigo)
    expect(described_class.trilha('urso-negro', 1, 1, 1, (400 * 1440) + 600, 96)).to eq([])
  end
end
