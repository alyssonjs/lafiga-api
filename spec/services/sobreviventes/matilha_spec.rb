# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Sobreviventes::Matilha do
  include ActiveSupport::Testing::TimeHelpers

  let(:inicio) { Time.utc(2026, 10, 19, 12) }

  before do
    travel_to(inicio) do
      dono = create(:user)
      @servidor, = Servidores::Cria.call(user: dono, semente: 7)
      Vilas::Entra.call(user: dono, servidor: @servidor)
      @mapa = @servidor.mapa_em_blocos
      @mundo = @servidor.mundo
      @sobrevivente = create(:sobrevivente, vila: @servidor.vila, user: dono)
      @mapa.update!(recursos: @mapa.recursos.merge('toca' => { 'col' => 60, 'lin' => 60 }))
      @mapa.garante_blocos!(Servidores::Recursos.blocos_do_raio(@mapa, 60, 60, 12))
      @mundo.update!(epoca_em: inicio, minuto_na_epoca: 181 * 1440 + 1200)
      @sobrevivente.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => 62, 'lin' => 60,
                                      'dia_da_chegada' => 180 }, batimento_em: inicio)
    end
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original do |_original, lados|
      lados == 20 ? 14 : 1
    end
  end

  def lobo
    described_class.lobos_do_mapa(@mapa).first&.last
  end

  def um_lobo!
    @mapa.update!(recursos: @mapa.reload.recursos.merge(
      'matilha_ausentes' => (2..3).map { |n| "bicho-lobo-#{n}-#{@mapa.id}" },
    ))
    described_class.solta!(@mapa, col: 61, lin: 60, agora: inicio)
    @sobrevivente.update!(posicao: @sobrevivente.posicao.merge('col' => lobo['col'] + 1, 'lin' => lobo['lin']))
  end

  it 'sela a mordida, aplica o dano e não morde duas vezes na mesma janela' do
    um_lobo!
    travel_to(inicio + 1.second) do
      primeiro = described_class.tique_no_mapa!(@mapa, agora: Time.current).first.fetch('mordida')
      expect(primeiro).to include('alvo' => @sobrevivente.id, 'natural' => 14, 'total' => 18,
                                 'ca' => 12, 'dano' => 4, 'desfecho' => 'fere')
      expect(@sobrevivente.reload.pv).to eq(4)
      expect(Dados::Rolagem.find_by!(chave: primeiro['chave']).selo_confere?).to be(true)
      described_class.tique_no_mapa!(@mapa, agora: Time.current)
      expect(@sobrevivente.reload.pv).to eq(4)
      expect(lobo['mordida']).to eq(primeiro)
    end
  end

  it 'fica na beira da fogueira acesa e não morde quem está na luz' do
    um_lobo!
    @sobrevivente.update!(posicao: @sobrevivente.posicao.merge('col' => 70, 'lin' => 60))
    @mapa.garante_blocos!([[1, 1]])
    bloco = @mapa.mapa_blocos.find_by!(bc: 1, bl: 1)
    fogo = { 'id' => 'peca-fogueira_apagada-70-60', 'tipo' => MapaBloco::PECA, 'peca' => 'fogueira_apagada',
             'col' => 70, 'lin' => 60, 'acesa' => true, 'apaga_em' => 181 * 1440 + 1300 }
    Sobreviventes::CacaNoMundo.grava!(bloco, bloco.objetos + [fogo], nil)
    [1, 6, 11].each do |segundos|
      travel_to(inicio + segundos.seconds) { described_class.tique_no_mapa!(@mapa, agora: Time.current) }
    end
    expect(lobo['mordida']).to be_nil
    expect(Sobreviventes::Termica.na_luz_plena?(dx: lobo['col'] - 70, dy: lobo['lin'] - 60)).to be(false)
    expect(Sobreviventes::Caca.distancia(lobo['col'], lobo['lin'], 70, 60)).to be <= 6
    expect(@sobrevivente.reload.pv).to eq(8)
  end

  it 'não morde quem acampa no refúgio da mata' do
    um_lobo!
    @sobrevivente.update!(posicao: @sobrevivente.posicao.merge('col' => 70, 'lin' => 60))
    @mapa.garante_blocos!([[1, 1]])
    bloco = @mapa.mapa_blocos.find_by!(bc: 1, bl: 1)
    refugio = { 'id' => 'lugar-refugio-1', 'tipo' => 'lugar', 'lugar' => 'refugio', 'nome' => 'Refúgio na mata',
                'col' => 70, 'lin' => 60, 'raio' => 4 }
    Sobreviventes::CacaNoMundo.grava!(bloco, bloco.objetos + [refugio], nil)
    luz = described_class.luz_do_mapa(@mapa, @servidor.vila, 181 * 1440 + 1200)
    expect([luz.call(70, 60), luz.call(75, 60), luz.call(80, 60)]).to eq([true, true, false])
    [1, 6, 11].each do |segundos|
      travel_to(inicio + segundos.seconds) { described_class.tique_no_mapa!(@mapa, agora: Time.current) }
    end
    expect(lobo['mordida']).to be_nil
    expect(@sobrevivente.reload.pv).to eq(8)
  end

  it 'trata a tocha vestida na mão à noite como acesa' do
    um_lobo!
    Sobreviventes::CatalogoDaColeta.semeia!
    Sobreviventes::Inventario.adiciona!(@sobrevivente, 'tocha-de-galho' => 1)
    Sobreviventes::Equipamento.vestir!(@sobrevivente, 'tocha-de-galho', 'off_hand', minuto: 181 * 1440 + 1200)

    travel_to(inicio + 1.second) { described_class.tique_no_mapa!(@mapa, agora: Time.current) }

    expect(lobo['mordida']).to be_nil
    expect(@sobrevivente.reload.pv).to eq(8)
  end

  it 'poupa a primeira noite individual e passa a caçar na segunda' do
    um_lobo!
    @sobrevivente.update!(posicao: @sobrevivente.posicao.merge('dia_da_chegada' => 181))
    travel_to(inicio + 1.second) { described_class.tique_no_mapa!(@mapa, agora: Time.current) }
    expect(lobo['mordida']).to be_nil
    @mundo.update!(epoca_em: inicio, minuto_na_epoca: 182 * 1440 + 1200)
    @mapa.reload
    @sobrevivente.update!(posicao: @sobrevivente.posicao.merge('col' => lobo['col'] + 1, 'lin' => lobo['lin']))
    travel_to(inicio + 6.seconds) { described_class.tique_no_mapa!(@mapa, agora: Time.current) }
    expect(lobo['mordida']).to include('alvo' => @sobrevivente.id)
  end

  it 'foge com dois PV e recolhe todo lobo vivo às 5h' do
    um_lobo!
    bloco, ferido = described_class.lobos_do_mapa(@mapa).first
    Sobreviventes::CacaNoMundo.grava!(bloco, Sobreviventes::CacaNoMundo.troca(bloco.objetos, ferido.merge('pv' => 2)), nil)
    travel_to(inicio + 1.second) { described_class.tique_no_mapa!(@mapa, agora: Time.current) }
    travel_to(inicio + 6.seconds) { described_class.tique_no_mapa!(@mapa, agora: Time.current) }
    expect(lobo).to be_nil
    described_class.solta!(@mapa, col: 61, lin: 60, agora: inicio + 1.day)
    @mundo.update!(epoca_em: inicio, minuto_na_epoca: 182 * 1440 + 300)
    @mapa.reload
    travel_to(inicio + 1.second) { described_class.tique_no_mapa!(@mapa, agora: Time.current) }
    expect(lobo).to be_nil
  end

  it 'a volta das 5h não tira a matilha da noite seguinte' do
    um_lobo!
    @mundo.update!(epoca_em: inicio, minuto_na_epoca: 182 * 1440 + 300)
    @mapa.reload
    travel_to(inicio + 1.second) { described_class.tique_no_mapa!(@mapa, agora: Time.current) }
    expect(lobo).to be_nil
    @mundo.update!(epoca_em: inicio, minuto_na_epoca: 182 * 1440 + 1200)
    @mapa.reload
    travel_to(inicio + 6.seconds) { described_class.tique_no_mapa!(@mapa, agora: Time.current) }
    expect(lobo).to include('id' => "bicho-lobo-1-#{@mapa.id}", 'estado' => 'vivo')
  end
end
