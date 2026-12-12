# frozen_string_literal: true

require 'rails_helper'

# A raça na sobrevivência (DD-06): o catálogo de Lafiga, só o deslocamento, a visão no escuro e as resistências.
RSpec.describe Sobreviventes::Raca do
  it 'o anão da colina: 25 ft, visão no escuro 60 ft, resistência a veneno' do
    expect(described_class.tracos(raca: 'dwarf', sub_raca: 'hill'))
      .to eq('deslocamento_ft' => 25, 'visao_no_escuro_ft' => 60, 'resistencias' => ['veneno'])
  end

  it 'o elfo da floresta anda 35 ft (a sub-raça muda o deslocamento)' do
    expect(described_class.tracos(raca: 'elf', sub_raca: 'wood')['deslocamento_ft']).to eq(35)
  end

  it 'o draconato branco resiste a frio (a ancestralidade troca o <damage>)' do
    expect(described_class.tracos(raca: 'dragonborn', sub_raca: 'white')['resistencias']).to eq(['frio'])
  end

  it 'o humano: sem visão no escuro e sem resistência' do
    expect(described_class.tracos(raca: 'human', sub_raca: 'standard'))
      .to eq('deslocamento_ft' => 30, 'visao_no_escuro_ft' => 0, 'resistencias' => [])
  end

  it 'recusa a raça desconhecida, a sub-raça que falta e a que não é dela' do
    expect { described_class.tracos(raca: 'orc_inventado', sub_raca: nil) }.to raise_error(ArgumentError, /desconhecida/)
    expect { described_class.tracos(raca: 'dwarf', sub_raca: nil) }.to raise_error(ArgumentError, /pede a sub-raça/)
    expect { described_class.tracos(raca: 'dwarf', sub_raca: 'wood') }.to raise_error(ArgumentError, /desconhecida/)
  end

  it 'o catálogo traz todas as raças do race_rules.yml, cada sub-raça com os traços' do
    catalogo = described_class.catalogo
    expect(catalogo.map { |r| r[:id] }).to match_array(RaceRules.rules.keys.map(&:to_s))
    catalogo.each do |r|
      if r[:exige_sub_raca]
        expect(r[:sub_racas]).to all(include(:id, :nome, tracos: include('deslocamento_ft' => be > 0)))
      else
        expect(r[:tracos]['deslocamento_ft']).to be > 0
      end
    end
  end
end
