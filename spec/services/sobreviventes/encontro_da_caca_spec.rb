# frozen_string_literal: true

require 'rails_helper'

# O encontro da caça (doc 52 C3): abre (trava o bicho e o bando, dá o alarme), fecha (confere o desfecho, grava o sangue).
RSpec.describe Sobreviventes::EncontroDaCaca do
  let(:group)  { create(:group) }
  let(:mundo)  { create(:mundo, group: group) }
  let(:vila)   { create(:vila, group: group) }
  let(:ana)    { create(:sobrevivente, vila: vila) }
  let(:beto)   { create(:sobrevivente, vila: vila) }
  let(:mapa)   { create(:battle_map, :vila, group: group) }
  let(:agora)  { Time.utc(2026, 10, 19, 12) }
  let(:minuto) { 10 * 1440 + 12 * 60 }
  let(:javali) { Sobreviventes::CacaNoMundo.novo_bicho('javali', 10, 10) }
  let(:outro)  { Sobreviventes::CacaNoMundo.novo_bicho('javali', 12, 10) }
  let(:longe)  { Sobreviventes::CacaNoMundo.novo_bicho('javali', 20, 10) }

  before { create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0, objetos: [javali, outro, longe]) }

  def abre(sobrevivente = ana, em: agora)
    described_class.abre!(sobrevivente, mapa: mapa, bc: 0, bl: 0, objeto_id: javali['id'], col: 8, lin: 10,
                                        minuto: minuto, agora: em)
  end

  def fecha(id, relatos, em: agora + 5.seconds, pv_do_heroi: ana.pv, rodadas: 1)
    described_class.fecha!(ana, mapa: mapa, encontro_id: id, bichos: relatos, rodadas: rodadas, pv_do_heroi: pv_do_heroi,
                                minuto: minuto, agora: em, mundo: mundo)
  end

  def bicho_no_bloco(id)
    mapa.mapa_blocos.find_by!(bc: 0, bl: 0).objetos.find { |o| o['id'] == id }
  end

  it 'abrir trava o bicho e o bando (e alarma o longe); um 2º sobrevivente é recusado e o mesmo é idempotente' do
    feito = abre[:encontro]
    expect(feito[:bichos].map { |b| b[:id] }).to eq([javali['id'], outro['id']])
    expect(feito[:bichos].first).to include(especie: 'javali', col: 10, lin: 10, bc: 0, bl: 0, virado: 'direita')
    expect(bicho_no_bloco(javali['id'])['encontro']).to include('id' => feito[:id], 'sob' => ana.id, 'pv0' => javali['pv'])
    expect(bicho_no_bloco(longe['id'])['alerta_ate']).to eq(minuto + 30)
    expect(bicho_no_bloco(longe['id'])['encontro']).to be_nil
    expect { abre(beto, em: agora + 1.minute) }.to raise_error(Sobreviventes::Caca::Recusa, /em combate/)
    expect(abre[:encontro][:id]).to eq(feito[:id])
    # expirado = solto
    expect { abre(beto, em: agora + 16.minutes) }.not_to raise_error
  end

  it 'fugiu ferido grava o sangue, solta o bicho e baixa o PV do herói' do
    id = abre[:encontro][:id]
    feito = fecha(id, [{ id: javali['id'], desfecho: 'fugiu', pv: 3, col: 16, lin: 10 },
                       { id: outro['id'], desfecho: 'ficou', pv: outro['pv'], col: 12, lin: 10 }], pv_do_heroi: ana.pv - 2)
    gravado = bicho_no_bloco(javali['id'])
    expect(gravado).to include('pv' => 3, 'col' => 16, 'lin' => 10, 'fugiu_em' => minuto)
    expect(gravado['encontro']).to be_nil
    expect(gravado['sangue']).to eq([10, 12, 14, 16].map { |c| { 'col' => c, 'lin' => 10, 'minuto' => minuto } })
    expect(bicho_no_bloco(outro['id'])['sangue']).to be_nil
    expect(feito[:sobrevivente][:pv]).to eq(ana.reload.pv)
    expect(ana.pv).to be < ana.pv_max
  end

  it 'a célula final que não anda no servidor recua pela reta até a 1ª livre (o sangue vem junto)' do
    id = abre[:encontro][:id]
    allow(Servidores::Recursos).to receive(:livre?).and_wrap_original { |m, b, g, c| [c.col, c.lin] == [16, 10] || [c.col, c.lin] == [15, 10] ? false : m.call(b, g, c) }
    fecha(id, [{ id: javali['id'], desfecho: 'fugiu', pv: 3, col: 16, lin: 10 },
               { id: outro['id'], desfecho: 'ficou', pv: outro['pv'], col: 12, lin: 10 }])
    gravado = bicho_no_bloco(javali['id'])
    expect(gravado).to include('col' => 14, 'lin' => 10)
    expect(gravado['sangue'].map { |p| p['col'] }).to eq([10, 12, 14])
  end

  it 'recusa PV que sobe, abatido com PV e distância demais' do
    id = abre[:encontro][:id]
    expect { fecha(id, [{ id: javali['id'], desfecho: 'ficou', pv: javali['pv'] + 1, col: 10, lin: 10 }]) }
      .to raise_error(Sobreviventes::Caca::Recusa, /não sobe/)
    expect { fecha(id, [{ id: javali['id'], desfecho: 'abatido', pv: 1, col: 10, lin: 10 }]) }
      .to raise_error(Sobreviventes::Caca::Recusa, /PV 0/)
    expect { fecha(id, [{ id: javali['id'], desfecho: 'fugiu', pv: 1, col: 30, lin: 10 }]) }
      .to raise_error(Sobreviventes::Caca::Recusa, /longe demais/)
    expect { fecha(id, [{ id: javali['id'], desfecho: 'ficou', pv: 1, col: 10, lin: 10 }], em: agora + 1.second) }
      .to raise_error(Sobreviventes::Caca::Recusa, /cedo demais/)
  end

  it 'abatido fica como o ataque deixa e o espanta recusa o bicho travado' do
    id = abre[:encontro][:id]
    expect do
      Sobreviventes::CacaNoMundo.espanta!(ana, mapa: mapa, bc: 0, bl: 0, objeto_id: javali['id'], col: 9, lin: 10, minuto: minuto, agora: agora)
    end.to raise_error(Sobreviventes::Caca::Recusa, /em combate/)
    fecha(id, [{ id: javali['id'], desfecho: 'abatido', pv: 0, col: 10, lin: 10 }])
    expect(bicho_no_bloco(javali['id'])).to include('estado' => 'abatido', 'pv' => 0)
    expect(bicho_no_bloco(javali['id'])['encontro']).to be_nil
  end

  it '(doc 54 §11 B3) recusa rodadas além do tempo real e dano além do teto das rodadas' do
    id = abre[:encontro][:id]
    expect { fecha(id, [{ id: javali['id'], desfecho: 'abatido', pv: 0, col: 10, lin: 10 }], rodadas: 50) }
      .to raise_error(Sobreviventes::Caca::Recusa, /rodadas demais/)
    stub_const('Sobreviventes::TetoDaLuta::DANO_POR_RODADA', 1)
    expect { fecha(id, [{ id: javali['id'], desfecho: 'abatido', pv: 0, col: 10, lin: 10 }]) }
      .to raise_error(Sobreviventes::Caca::Recusa, /dano demais/)
    expect(bicho_no_bloco(javali['id'])['encontro']).to include('id' => id)
  end
end
