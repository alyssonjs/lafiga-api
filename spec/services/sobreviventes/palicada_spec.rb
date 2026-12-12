# frozen_string_literal: true

require 'rails_helper'

# A paliçada do jogador e a brecha (R4, DD-188): o anel em volta de um centro, puro sobre a lista de peças; o anel da vila
# da coluna que o `GET …/vila` mostra; e o morador salvo que destrava o ofício.
RSpec.describe Sobreviventes::Palicada do
  let(:centro) { { 'col' => 50, 'lin' => 50 } }

  def trecho(col, lin, peca = 'trecho_de_palicada', extra = {})
    { 'id' => "peca-#{peca}-#{col}-#{lin}", 'tipo' => 'peca', 'peca' => peca, 'col' => col, 'lin' => lin }.merge(extra)
  end

  # o quadrado de lado 2 * r + 1 em volta do centro (r células do centro até o trecho), com as células de `vaos` vazias
  def quadrado(r, vaos: [])
    cs = (-r..r).flat_map { |d| [[-r, d], [r, d], [d, -r], [d, r]] }.uniq
    cs.reject { |dc, dl| vaos.include?([dc, dl]) }.map { |dc, dl| trecho(50 + dc, 50 + dl) }
  end

  describe '.anel' do
    it 'sem nada, o anel está aberto e as brechas são as células do contorno do raio' do
      anel = described_class.anel([], centro: centro, raio: 3)
      expect(anel[:fechado]).to be(false)
      # o contorno de um quadrado de lado 7 sem os 4 cantos: a busca para ao tocar o contorno, e o canto só se alcança por ele
      expect(anel[:brechas].size).to eq(20)
      expect(anel[:portoes]).to eq([])
    end

    it 'o quadrado de trechos fecha o anel; um portão no lugar de um trecho continua fechado e é listado' do
      expect(described_class.anel(quadrado(4), centro: centro, raio: 8)).to include(fechado: true, brechas: [])

      pecas = quadrado(4, vaos: [[4, 0]]) + [trecho(54, 50, 'portao_da_palicada', 'aberto' => true)]
      anel = described_class.anel(pecas, centro: centro, raio: 8)
      expect(anel).to include(fechado: true, brechas: [])
      expect(anel[:portoes]).to eq([{ col: 54, lin: 50, aberto: true }])
    end

    it 'uma brecha de UMA célula é brecha: o anel abre e o escape aparece no contorno' do
      anel = described_class.anel(quadrado(4, vaos: [[4, 0]]), centro: centro, raio: 8)
      expect(anel[:fechado]).to be(false)
      expect(anel[:brechas]).not_to be_empty
      expect(anel[:brechas]).to all(satisfy { |b| [(b[:col] - 50).abs, (b[:lin] - 50).abs].max == 8 })
    end

    it 'duas peças que se encostam só pelo canto fecham (a busca é nas 4 vizinhas)' do
      diagonal = quadrado(4, vaos: [[4, 4]]) # o canto fica vazio, mas os vizinhos [4,3] e [3,4] se tocam só na diagonal
      expect(described_class.anel(diagonal, centro: centro, raio: 8)[:fechado]).to be(true)
    end

    it 'o anel fora do raio não conta, e o raio passa de 30 só até 30' do
      expect(described_class.anel(quadrado(10), centro: centro, raio: 6)[:fechado]).to be(false)
      expect(described_class.anel(quadrado(10), centro: centro, raio: 99)[:fechado]).to be(true)
    end
  end

  describe '.morador_salvo?' do
    let(:mapa) { double(recursos: { 'vila_da_coluna' => { 'moradores' => [{ 'id' => 'tome', 'estado' => 'morando' }, { 'id' => 'bruno', 'estado' => 'trancado' }] } }) }

    it 'só o morador fora do estado trancado; sem a vila, falso' do
      expect(described_class.morador_salvo?(mapa, 'tome')).to be(true)
      expect(described_class.morador_salvo?(mapa, 'bruno')).to be(false)
      expect(described_class.morador_salvo?(mapa, 'ise')).to be(false)
      expect(described_class.morador_salvo?(double(recursos: {}), 'tome')).to be(false)
      expect(described_class.morador_salvo?(nil, 'tome')).to be(false)
    end
  end

  describe '.da_vila' do
    let(:group) { create(:group) }
    let(:mapa)  { create(:battle_map, :vila, group: group) }

    it 'sem a vila da coluna, nada; com ela, o anel em volta do centro' do
      expect(described_class.da_vila(mapa)).to be_nil

      mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => { 'col' => 20, 'lin' => 20, 'moradores' => [] }))
      aberto = described_class.da_vila(mapa.reload, raio: 6)
      expect(aberto[:fechado]).to be(false)
      expect(aberto[:brechas]).not_to be_empty
    end
  end
end
