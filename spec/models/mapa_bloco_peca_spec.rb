# frozen_string_literal: true

require 'rails_helper'

# A PEÇA no bloco (L1.13): o tipo de objeto do servidor para o que o kit do inventário põe no chão (a fogueira e o
# alpendre, `config/mundo/termica.json`), com o estado em inteiros e booleanos.
RSpec.describe MapaBloco, type: :model do
  let(:mapa)  { create(:battle_map, :vila) }
  let(:bloco) { build(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0) }

  def peca(**extra)
    { 'id' => 'p1', 'tipo' => 'peca', 'peca' => 'fogueira_apagada', 'col' => 5, 'lin' => 5, 'acesa' => false,
      'coifa' => false, 'combustivel_min' => 180 }.merge(extra.stringify_keys)
  end

  it 'aceita a fogueira (apagada ou acesa) e o alpendre' do
    bloco.objetos = [
      peca,
      peca(id: 'p2', col: 7, acesa: true, desde: 800, apaga_em: 980, molhada_ate: 700, coifa: true),
      peca(id: 'p3', peca: 'alpendre', col: 10, lugares: 2, faixas: 1, camas: 0, colunas: 2, linhas: 1).except('acesa', 'coifa', 'combustivel_min'),
    ]
    expect(bloco).to be_valid
  end

  it 'recusa a peça fora do vocabulário, o estado que não é inteiro e o booleano que não é booleano' do
    bloco.objetos = [peca(peca: 'forja')]
    expect(bloco).not_to be_valid
    expect(bloco.errors[:objetos].first).to include('peca fora do vocabulário')

    bloco.objetos = [peca(combustivel_min: 12.5)]
    expect(bloco).not_to be_valid
    expect(bloco.errors[:objetos].first).to include('combustivel_min deve ser um inteiro a partir de 0')

    bloco.objetos = [peca(apaga_em: -1)]
    expect(bloco).not_to be_valid

    bloco.objetos = [peca(acesa: 'sim')]
    expect(bloco).not_to be_valid
    expect(bloco.errors[:objetos].first).to include('acesa é true ou false')
  end
end
