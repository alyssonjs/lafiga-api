# frozen_string_literal: true

require 'rails_helper'

# A população da fauna (doc 52 C1.2): os casos do `config/mundo/caca_casos.json`, os mesmos do front.
RSpec.describe Sobreviventes::PopulacaoDaFauna do
  casos = JSON.parse(Rails.root.join('config/mundo/caca_casos.json').read)

  it 'o sorteio sai igual ao do gerador do front, inclusive na semente de 32 bits' do
    casos.fetch('sorteio').each do |c|
      expect(described_class.sorteio(c['sistema'], c['col'], c['lin'], c['semente'])).to eq(c['valor']), c['sistema']
    end
  end

  it 'o território: o lado da grade, a capacidade e o candidato do quadrado' do
    casos.fetch('territorio').each do |c|
      expect(described_class.lado(c['especie'])).to eq(c['lado'])
      expect(described_class.capacidade(c['especie'])).to eq(c['capacidade'])
      expect(described_class.candidato(c['especie'], c['gx'], c['gy'], c['semente'])).to eq(c['candidato'])
    end
  end

  it 'a população pela estação e pela hora: a hibernação, o abrigo, os filhotes e o humor' do
    casos.fetch('populacao').each do |c|
      e = c['entrada']
      expect(described_class.populacao(e['especie'], e['gx'], e['gy'], e['semente'], e['minuto'])).to eq(c['espera']), c['nome']
    end
  end
end
