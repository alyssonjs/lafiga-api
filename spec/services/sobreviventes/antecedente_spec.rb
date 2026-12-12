# frozen_string_literal: true

require 'rails_helper'

# O antecedente na criação (DD-112, DD-116; `design/ui/README.md` §4). Os casos do bônus em
# `config/mundo/antecedentes_casos.json` são os mesmos do front (`front-lafiga/src/jogo/regras/antecedente.bdd.test.ts`).
RSpec.describe Sobreviventes::Antecedente do
  casos = JSON.parse(Rails.root.join('config/mundo/antecedentes_casos.json').read)

  casos.fetch('bonus').each do |caso|
    it "o bônus: #{caso['nome']}" do
      e = caso['entrada']
      esperado = caso['esperado']
      conta = lambda do
        bonus = described_class.bonus(antecedente: e['antecedente'], modo: e['modo'], atributos: e['atributos'])
        [bonus, described_class.aplica(e['base'], bonus)]
      end
      if esperado['erro']
        expect { conta.call }.to raise_error(ArgumentError, esperado['erro'])
      else
        expect(conta.call).to eq([esperado['bonus'], esperado['atributos']])
      end
    end
  end

  it 'os 13 do PHB; os itens existem na coleta e nenhum fecha um passo do tutorial' do
    expect(described_class::IDS).to match_array(described_class::PHB.keys)
    described_class::IDS.each do |id|
      itens = described_class.itens_iniciais(id)
      expect(itens.keys - Sobreviventes::Coleta::ITENS.keys - described_class::LEMBRANCAS.keys).to be_empty, id
      expect(itens.keys & described_class::NUNCA_NO_INICIO).to be_empty, id
    end
    expect(described_class::LEMBRANCAS.values.map { |l| l['peso_g'] }.uniq).to eq([0])
  end

  it 'só o Forasteiro tem a vantagem no forrageio' do
    expect(described_class::IDS.select { |id| described_class.vantagem_no_forrageio?(id) }).to eq(%w[outlander])
    expect(described_class.vantagem_no_forrageio?(nil)).to be(false)
  end
end
