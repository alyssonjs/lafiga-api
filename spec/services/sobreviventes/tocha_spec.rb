# frozen_string_literal: true

require 'rails_helper'

# A tocha que queima (DD-186): vestir acende e marca o fim na agenda, tirar guarda o resto, o fim gasta a unidade e solta a
# mão (o evento velho não faz nada), e a chuva forte apaga a de quem está sem abrigo.
RSpec.describe Sobreviventes::Equipamento, 'a tocha que queima' do
  include ActiveSupport::Testing::TimeHelpers

  # o dia 240, às 2h, no fator 40: 1 min de jogo = 1,5 s real
  let(:m0)     { 345_720 }
  let(:inicio) { Time.utc(2026, 10, 9, 12) }
  let(:group)  { create(:group) }
  let!(:mundo) { create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: m0, fator: 40) }
  let(:vila)   { create(:vila, group: group) }
  let!(:ana)   { create(:sobrevivente, vila: vila, nome: 'Ana') }

  before do
    Sobreviventes::CatalogoDaColeta.semeia!
    Sobreviventes::Inventario.adiciona!(ana, 'tocha-de-galho' => 2)
  end

  def real(minuto)
    inicio + (((minuto - m0) * 3) + 1).div(2).seconds
  end

  def corre!(minuto)
    r = travel_to(real(minuto)) { Mundo::Avanca.call(mundo, agora: Time.current) }
    expect(r.erro).to be_nil
  end

  def veste!(minuto, casa: 'main_hand', quem: ana)
    described_class.vestir!(quem, 'tocha-de-galho', casa, minuto: minuto)
  end

  def tochas(quem = ana)
    quem.itens.joins(:item).find_by(items: { api_index: 'tocha-de-galho' })
  end

  it 'vestir acende e marca o fim; tirar guarda o resto; vestir de novo retoma dali' do
    expect(veste!(m0)).to contain_exactly(include(api_index: 'tocha-de-galho', casa: 'main_hand', queima_ate: m0 + 240))
    evento = mundo.eventos.find_by(tipo: 'tocha_apaga')
    expect(evento).to have_attributes(minuto: m0 + 240, chave: "tocha_apaga:sob-#{ana.id}:min-#{m0 + 240}")
    expect(evento.dados).to eq('sobrevivente_id' => ana.id, 'queima_ate' => m0 + 240)

    expect(described_class.tirar!(ana, 'main_hand', minuto: m0 + 100)).to eq([])
    expect(tochas).to have_attributes(quantidade: 2, resto_min: 140)
    expect(Sobreviventes::Inventario.para_api(ana)[:itens].first).to include(resto_min: 140)

    expect(veste!(m0 + 200).first).to include(queima_ate: m0 + 340)
    expect(tochas.resto_min).to be_nil
    expect(mundo.eventos.where(tipo: 'tocha_apaga').pluck(:minuto)).to contain_exactly(m0 + 240, m0 + 340)
  end

  it 'no fim, gasta 1 unidade e solta a mão; o evento velho (a tocha tirada e reacesa) não faz nada' do
    veste!(m0)
    corre!(m0 + 240)
    expect(ana.equipados.count).to eq(0)
    expect(tochas).to have_attributes(quantidade: 1, resto_min: nil)
    expect(mundo.eventos.find_by(tipo: 'tocha_apaga').resultado).to eq('sobrevivente_id' => ana.id, 'fim' => 'apagou')

    # a outra: acesa em m0+240, tirada com 100 min de queima e reacesa em m0+400 (acaba em m0+540)
    veste!(m0 + 240)
    described_class.tirar!(ana, 'main_hand', minuto: m0 + 340)
    veste!(m0 + 400)
    corre!(m0 + 480) # o evento de m0+480 (a tocha acesa em m0+240) já mudou
    expect(ana.equipados.pluck(:queima_ate)).to eq([m0 + 540])
    expect(mundo.eventos.find_by(tipo: 'tocha_apaga', minuto: m0 + 480).resultado).to include('fim' => 'ja_mudou')
    corre!(m0 + 540)
    expect(ana.equipados.count).to eq(0)
    expect(Sobreviventes::Inventario.quantidades(ana)).not_to have_key('tocha-de-galho')
  end

  it 'a chuva forte apaga a tocha de quem está sem abrigo (guarda o resto) e poupa quem está abrigado' do
    bia = create(:sobrevivente, vila: vila, nome: 'Bia', abrigo: { 'battle_map_id' => 1, 'bc' => 0, 'bl' => 0, 'objeto_id' => 'peca-alpendre-1-1' })
    Sobreviventes::Inventario.adiciona!(bia, 'tocha-de-galho' => 2)
    veste!(m0)
    veste!(m0, quem: bia)

    chuva = m0 + 30
    Mundo::Agenda::Clima.marca(mundo, vila, minuto: chuva, chuva: 'forte', duracao_min: 60)
    corre!(chuva)

    expect(ana.equipados.count).to eq(0)
    expect(tochas).to have_attributes(quantidade: 2, resto_min: 210)
    expect(bia.equipados.pluck(:queima_ate)).to eq([m0 + 240])
    expect(mundo.eventos.where(tipo: 'clima').order(:minuto).first.resultado).to include('tochas_apagadas' => [ana.id])

    # na chuva forte, sem abrigo, não se acende; abrigada, sim
    expect { veste!(chuva + 1) }.to raise_error(described_class::Recusa, 'a chuva forte apaga a tocha')
    expect { veste!(chuva + 1, casa: 'off_hand', quem: bia) }.not_to raise_error
  end
end
