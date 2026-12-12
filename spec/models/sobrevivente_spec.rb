# frozen_string_literal: true

require 'rails_helper'

# O sobrevivente (L1.10, `sobrevivencia.md` §4.1): a matriz padrão, 2 perícias da lista, PV 8 + CON, um por conta e vila.
RSpec.describe Sobrevivente, type: :model do
  subject(:sobrevivente) { build(:sobrevivente) }

  it 'a fábrica é válida' do
    expect(sobrevivente).to be_valid
  end

  describe 'os atributos' do
    it 'aceitam a matriz padrão em qualquer ordem' do
      sobrevivente.atributos = { 'str' => 8, 'dex' => 10, 'con' => 12, 'int' => 13, 'wis' => 14, 'cha' => 15 }
      expect(sobrevivente).to be_valid
    end

    it 'recusam um valor fora da matriz' do
      sobrevivente.atributos = sobrevivente.atributos.merge('str' => 16)
      expect(sobrevivente).not_to be_valid
      expect(sobrevivente.errors[:atributos].join).to include('matriz padrão')
    end

    it 'recusam um valor repetido' do
      sobrevivente.atributos = sobrevivente.atributos.merge('cha' => 15)
      expect(sobrevivente).not_to be_valid
    end

    it 'recusam um atributo faltando' do
      sobrevivente.atributos = sobrevivente.atributos.except('cha')
      expect(sobrevivente).not_to be_valid
      expect(sobrevivente.errors[:atributos].join).to include('os 6')
    end

    it 'recusam valor em texto' do
      sobrevivente.atributos = sobrevivente.atributos.merge('str' => '15')
      expect(sobrevivente).not_to be_valid
    end
  end

  describe 'as perícias' do
    it 'são 2, diferentes, da lista de 6' do
      expect(build(:sobrevivente, pericias: %w[medicine stealth])).to be_valid
      expect(build(:sobrevivente, pericias: %w[athletics])).not_to be_valid
      expect(build(:sobrevivente, pericias: %w[athletics athletics])).not_to be_valid
      expect(build(:sobrevivente, pericias: %w[athletics survival nature])).not_to be_valid
      expect(build(:sobrevivente, pericias: %w[athletics arcana])).not_to be_valid
    end
  end

  describe 'o antecedente (DD-112, DD-116)' do
    it 'a matriz conta sem o bônus do antecedente; o bônus é +2/+1 ou +1/+1/+1' do
      sobrevivente.assign_attributes(antecedente: 'acolyte', pericias: %w[athletics survival],
                                     atributos: sobrevivente.atributos.merge('int' => 14, 'cha' => 9),
                                     bonus_de_atributo: { 'int' => 2, 'cha' => 1 })
      expect(sobrevivente).to be_valid
      sobrevivente.bonus_de_atributo = { 'int' => 3 }
      expect(sobrevivente).not_to be_valid
      expect(sobrevivente.errors[:bonus_de_atributo]).to be_present
    end

    it 'as perícias: as 2 livres mais as do antecedente que são da vila; o antecedente fora do catálogo recusa' do
      expect(build(:sobrevivente, antecedente: 'outlander', pericias: %w[athletics survival nature medicine])).to be_valid
      expect(build(:sobrevivente, antecedente: 'outlander', pericias: %w[athletics survival nature])).not_to be_valid
      expect(build(:sobrevivente, antecedente: 'outlander', pericias: %w[nature medicine stealth perception])).not_to be_valid
      expect(build(:sobrevivente, antecedente: 'inventado')).not_to be_valid
    end
  end

  describe 'o PV e a exaustão' do
    it 'PV = 8 + mod. de CON, no mínimo 1' do
      expect(described_class.pv_iniciais(15)).to eq(10)
      expect(described_class.pv_iniciais(10)).to eq(8)
      expect(described_class.pv_iniciais(8)).to eq(7)
      expect(described_class.pv_iniciais(1)).to eq(3)
    end

    it 'o modificador arredonda para baixo' do
      expect([8, 9, 10, 11, 12, 13, 15].map { |v| described_class.modificador(v) }).to eq([-1, -1, 0, 0, 1, 1, 2])
    end

    it 'o PV não passa do máximo' do
      sobrevivente.pv = 9
      expect(sobrevivente).not_to be_valid
    end

    it 'a exaustão vai de 0 a 6' do
      expect(build(:sobrevivente, exaustao: 6)).to be_valid
      expect(build(:sobrevivente, exaustao: 7)).not_to be_valid
      expect(build(:sobrevivente, exaustao: -1)).not_to be_valid
    end
  end

  it 'nasce no estado inicial do §4.1' do
    s = create(:sobrevivente)
    expect(s.attributes.slice('exaustao', 'meios_dias_sem_comer', 'horas_vividas_sem_descanso', 'periodos_seguidos',
                              'dados_de_vida', 'proficiencia', 'come_da_pilha', 'molhado_ate', 'caido_em', 'morto_em'))
      .to eq('exaustao' => 0, 'meios_dias_sem_comer' => 0, 'horas_vividas_sem_descanso' => 0, 'periodos_seguidos' => 0,
             'dados_de_vida' => 1, 'proficiencia' => 2, 'come_da_pilha' => false, 'molhado_ate' => nil,
             'caido_em' => nil, 'morto_em' => nil)
  end

  it 'um por conta em cada vila' do
    s = create(:sobrevivente)
    expect(build(:sobrevivente, vila: s.vila, user: s.user)).not_to be_valid
    expect(build(:sobrevivente, user: s.user)).to be_valid
  end

  it 'o peso do inventário em gramas inteiros' do
    s = create(:sobrevivente)
    graveto = Item.create!(api_index: 'graveto-teste', name: 'Graveto', kind: 'material', weight_kg: BigDecimal('0.25'))
    pedra = Item.create!(api_index: 'pedra-teste', name: 'Pedra', kind: 'material', weight_kg: nil)
    s.itens.create!(item: graveto, quantidade: 3)
    s.itens.create!(item: pedra, quantidade: 2)
    expect(s.peso_g).to eq(750)
    expect(s.itens.build(item: graveto, quantidade: 1)).not_to be_valid
    expect(SobreviventeItem.new(sobrevivente: s, item: pedra, quantidade: 0)).not_to be_valid
  end
end
