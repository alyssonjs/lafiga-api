# frozen_string_literal: true

require 'rails_helper'

# A volta de quem morreu na agenda (L1.14; DD-10; plano D11): os PV cheios e +1 de exaustão (no máximo 5), uma vez só;
# reprocessar devolve o mesmo resultado e não grava nada.
RSpec.describe Mundo::Agenda::Retorno do
  let(:group) { create(:group) }
  let(:mundo) { create(:mundo, group: group, epoca_em: Time.utc(2026, 10, 9, 12), minuto_na_epoca: 720, fator: 40) }
  let(:vila)  { create(:vila, group: group) }
  let(:ana)   { create(:sobrevivente, vila: vila, exaustao: 2) }
  let(:graveto) { Item.create!(api_index: 'graveto-retorno', name: 'Graveto', kind: 'material') }

  def morre!(minuto = 800)
    Sobreviventes::Saude.morre_e_marca_a_volta!(ana.reload, minuto: minuto, mundo: mundo)
    mundo.eventos.find_by!(chave: "retorno:#{ana.id}:#{minuto}")
  end

  def retrato
    [ana.reload.attributes.except('updated_at'), mundo.eventos.order(:id).pluck(:chave)]
  end

  def processa_duas_vezes(evento)
    primeiro = described_class.call(evento, Mundo::Relogio.momento(evento.minuto))
    depois = retrato
    segundo = described_class.call(evento.reload, Mundo::Relogio.momento(evento.minuto))
    expect(segundo).to eq(primeiro)
    expect(retrato).to eq(depois)
    primeiro
  end

  it 'marca a volta 30 s reais depois (20 min de jogo no fator 40), com a exaustão da hora da morte' do
    evento = morre!
    expect(evento).to have_attributes(tipo: 'retorno', minuto: 820)
    expect(evento.dados).to eq('sobrevivente_id' => ana.id, 'morto_em' => 800, 'exaustao' => 2)
  end

  it 'volta de pé com +1 de exaustão e os PV cheios, uma vez só' do
    fim = processa_duas_vezes(morre!)
    expect(fim).to eq('sobrevivente_id' => ana.id, 'morto_em' => 800, 'exaustao' => 3, 'pv' => 8)
    expect(ana.reload).to have_attributes(pv: 8, exaustao: 3, morto_em: nil, caido_em: nil)
  end

  it 'com itens no corpo, o morto_em fica (a âncora do corpo) depois da volta' do
    ana.itens.create!(item: graveto, quantidade: 1)
    processa_duas_vezes(morre!)
    expect(ana.reload).to have_attributes(pv: 8, morto_em: 800)
    expect(Sobreviventes::Saude.estado(ana)).to eq('vivo')
    expect(Sobreviventes::Saude.corpo?(ana)).to be(true)
  end

  it 'a volta de uma morte antiga não levanta quem morreu de novo' do
    antigo = morre!(800)
    described_class.call(antigo, Mundo::Relogio.momento(820))
    novo = morre!(900)
    fim = processa_duas_vezes(antigo)
    expect(fim['morto_em']).to eq(800)
    expect(Sobreviventes::Saude.morto?(ana.reload)).to be(true)
    expect(described_class.call(novo, Mundo::Relogio.momento(920))).to include('exaustao' => 4)
    expect(ana.reload).to have_attributes(pv: 8, exaustao: 4)
  end
end
