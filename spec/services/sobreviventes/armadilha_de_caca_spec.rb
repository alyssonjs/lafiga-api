# frozen_string_literal: true

require 'rails_helper'

# A armadilha de caça (doc 52 C4, lote C): armar, o bicho que cai, o preso que escapa ou morre, recolher. Os dados saem de uma fila
# pelo stub da fonte HMAC (Dados::Fonte::Hmac#d); a população da fauna é fixada (o teste é da armadilha, não do sorteio do mundo).
RSpec.describe Sobreviventes::ArmadilhaDeCaca do
  let(:group) { create(:group) }
  let!(:mundo) { create(:mundo, group: group) }
  let(:vila)  { create(:vila, group: group) }
  let(:ana)   { create(:sobrevivente, vila: vila) }
  let(:mapa)  { create(:battle_map, :vila, group: group) }
  let(:fila)  { [] }
  let(:raposa) { Sobreviventes::CacaNoMundo.novo_bicho('raposa', 12, 10).merge('territorio' => [0, 0]) }

  before do
    Sobreviventes::CatalogoDaColeta.semeia!
    create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0, objetos: [raposa])
    Sobreviventes::Inventario.adiciona!(ana, 'armadilha-de-caca' => 1)
    allow(Sobreviventes::PopulacaoDaFauna).to receive(:populacao).and_return('acordado' => true, 'quantos' => 5, 'hibernando' => false)
    allow(Sobreviventes::PopulacaoDaFauna).to receive(:a_vista?).and_return(true)
    allow(Sobreviventes::PopulacaoDaFauna).to receive(:candidato).and_return([12, 10])
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original { |m, lados| fila.empty? ? m.call(lados) : fila.shift }
  end

  def arma!
    Sobreviventes::Acampamento.coloca!(ana, mapa: mapa, col: 10, lin: 10, item: 'armadilha-de-caca', minuto: 100)
  end

  def bloco = mapa.mapa_blocos.find_by!(bc: 0, bl: 0)
  def peca = bloco.objetos.find { |o| o['tipo'] == MapaBloco::PECA }
  def bicho = bloco.objetos.find { |o| o['tipo'] == MapaBloco::BICHO }

  def passo!
    evento = mundo.eventos.where(tipo: 'armadilha', processado_em: nil).order(:minuto).first
    resultado = Mundo::Agenda::Armadilha.call(evento, Mundo::Relogio.momento(evento.minuto))
    evento.update!(processado_em: Time.current)
    [evento, resultado]
  end

  it 'arma pelo coloca! (peça armada, evento marcado) e recolhe devolvendo o item' do
    arma!
    expect(peca).to include('peca' => 'armadilha_de_caca', 'estado' => 'armada')
    expect(mundo.eventos.where(tipo: 'armadilha').pluck(:minuto)).to eq([160])
    expect(Sobreviventes::Inventario.quantidades(ana)['armadilha-de-caca'].to_i).to eq(0)
    described_class.recolhe!(ana, mapa: mapa, col: 10, lin: 10)
    expect(peca).to be_nil
    expect(Sobreviventes::Inventario.quantidades(ana)['armadilha-de-caca']).to eq(1)
  end

  it 'o bicho que passa e falha na salvaguarda fica preso na célula, e o repovoa não o apaga' do
    arma!
    fila.push(1, 2, 2) # passa (1d6=1), salvaguarda 2+2=4 < 13, dano 2: a raposa (3 PV) fica com 1
    _, r = passo!
    expect(r).to include('estado' => 'presa', 'desfecho' => 'preso', 'dano' => 2)
    expect(bicho).to include('preso' => true, 'pv' => 1, 'col' => 10, 'lin' => 10, 'armadilha' => { 'col' => 10, 'lin' => 10 })
    expect(peca).to include('estado' => 'presa', 'bicho_id' => bicho['id'])
    Sobreviventes::CacaNoMundo.tira_a_carcaca!(mapa, bicho)
    expect(bicho).to be_present
  end

  it 'o preso que falha em escapar morre e a carcaça fica abatida (o abate a aceita)' do
    arma!
    fila.push(1, 2, 2)
    passo!
    fila.push(1) # FOR 8 (-1): 0 < 13, 1 de dano: 1 PV → 0
    _, r = passo!
    expect(r).to include('estado' => 'disparada', 'desfecho' => 'morreu')
    expect(bicho).to include('estado' => 'abatido', 'pv' => 0)
    expect(bicho).not_to have_key('preso')
    Sobreviventes::Inventario.adiciona!(ana, 'lasca-de-pedra' => 1)
    fila.push(15)
    expect { Sobreviventes::CacaNoMundo.abate!(ana, mapa: mapa, bc: 0, bl: 0, objeto_id: bicho['id'], col: 10, lin: 10, acao: 'carnear', minuto: 400, mundo: mundo) }
      .not_to raise_error
  end

  it 'o preso que passa no teste de FOR escapa e a peça fica disparada' do
    arma!
    fila.push(1, 2, 2)
    passo!
    fila.push(20)
    _, r = passo!
    expect(r).to include('estado' => 'disparada', 'desfecho' => 'escapou', 'escapou' => true)
    expect(bicho).not_to have_key('preso')
    expect(bicho['pv']).to eq(1)
  end

  it 'reprocessar o mesmo passo dá o mesmo resultado e não mexe no bloco' do
    arma!
    fila.push(1, 2, 2)
    evento, primeiro = passo!
    antes = bloco.objetos
    segundo = Mundo::Agenda::Armadilha.call(evento, Mundo::Relogio.momento(evento.minuto))
    expect(segundo).to eq(primeiro)
    expect(bloco.objetos).to eq(antes)
  end
end
