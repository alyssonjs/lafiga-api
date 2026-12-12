# frozen_string_literal: true

require 'rails_helper'

# Os moradores da vila da coluna (R3): abrir a porta (longe, com lobo, ok, idempotente), o caído e a manhã.
RSpec.describe Servidores::Moradores do
  include ActiveSupport::Testing::TimeHelpers

  let(:inicio) { Time.utc(2026, 10, 20, 12) }
  let(:vila_semeada) do
    { 'col' => 60, 'lin' => 60,
      'casas' => [{ 'col' => 58, 'lin' => 58, 'asset' => 'casa_pequena', 'porta' => { 'col' => 58, 'lin' => 60 }, 'morador' => 'tome' },
                  { 'col' => 62, 'lin' => 58, 'asset' => 'casa_pequena', 'porta' => { 'col' => 62, 'lin' => 60 }, 'morador' => 'ise' },
                  { 'col' => 66, 'lin' => 58, 'asset' => 'cabana_de_tora', 'porta' => { 'col' => 66, 'lin' => 60 }, 'morador' => 'bruno' }],
      'marcos' => [],
      'moradores' => [{ 'id' => 'tome', 'nome' => 'Tomé', 'oficio' => 'construtor', 'estado' => 'trancado', 'casa' => 0 },
                      { 'id' => 'ise', 'nome' => 'Dona Ise', 'oficio' => 'ferreira', 'estado' => 'trancado', 'casa' => 1 },
                      { 'id' => 'bruno', 'nome' => 'Bruno', 'oficio' => 'coureiro', 'estado' => 'trancado', 'casa' => 2 }] }
  end

  before do
    travel_to(inicio) do
      dono = create(:user)
      @servidor, = Servidores::Cria.call(user: dono, semente: 7)
      Vilas::Entra.call(user: dono, servidor: @servidor)
      @mapa = @servidor.mapa_em_blocos
      @sobrevivente = create(:sobrevivente, vila: @servidor.vila, user: dono)
      @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => vila_semeada))
      @mapa.garante_blocos!(Servidores::Recursos.blocos_do_raio(@mapa, 60, 60, 12))
    end
  end

  def perto_da_porta!(col: 58, lin: 61)
    @sobrevivente.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => col, 'lin' => lin })
  end

  def estado(npc)
    @mapa.reload.recursos.dig('vila_da_coluna', 'moradores').find { |m| m['id'] == npc }['estado']
  end

  def lobo!(col, lin)
    Sobreviventes::CacaNoMundo.poe!(@mapa, col: col, lin: lin, especie: 'lobo')
  end

  describe '.abre!' do
    it 'recusa longe da porta e com lobo por perto, sem mudar o estado' do
      perto_da_porta!(col: 40, lin: 40)
      expect { described_class.abre!(@mapa, @sobrevivente, 'tome', minuto: 100) }
        .to raise_error(described_class::Recusa, 'longe demais da porta')
      perto_da_porta!
      lobo!(63, 63)
      expect { described_class.abre!(@mapa, @sobrevivente, 'tome', minuto: 100) }
        .to raise_error(described_class::Recusa, 'os lobos ainda rondam a casa')
      expect(estado('tome')).to eq('trancado')
    end

    it 'abre com a matilha longe, põe o morador na cama da casa e é idempotente' do
      lobo!(60, 80) # a 20 células do centro
      perto_da_porta!
      primeiro = described_class.abre!(@mapa, @sobrevivente, 'tome', minuto: 100)
      expect(primeiro[:ja_estava]).to be(false)
      expect(primeiro[:morador]).to include(id: 'tome', estado: 'morando', cama: 0)
      segundo = described_class.abre!(@mapa, @sobrevivente, 'tome', minuto: 120)
      expect(segundo[:ja_estava]).to be(true)
      expect(@mapa.reload.recursos.dig('vila_da_coluna', 'moradores', 0, 'libertado_em')).to eq(100)
    end

    it 'o lobo ferido, na faixa da fuga, não segura a porta' do
      lobo!(61, 61)
      bloco = @mapa.mapa_blocos.find_by!(bc: 61.div(MapaBloco::LADO), bl: 61.div(MapaBloco::LADO))
      bloco.update!(objetos: bloco.objetos.map { |o| o['tipo'] == MapaBloco::BICHO ? o.merge('pv' => 2) : o })
      perto_da_porta!
      expect(described_class.abre!(@mapa, @sobrevivente, 'tome', minuto: 100)[:morador][:estado]).to eq('morando')
    end

    it 'dá não encontrado para o morador que não existe' do
      expect { described_class.abre!(@mapa, @sobrevivente, 'fantasma', minuto: 1) }
        .to raise_error(described_class::NaoEncontrado)
    end
  end

  describe 'o caído, o socorro e a manhã' do
    before do
      perto_da_porta!
      described_class.abre!(@mapa, @sobrevivente, 'tome', minuto: 1440 + 600)
    end

    it 'o socorro antes da manhã devolve o morador à cama' do
      described_class.cai!(@mapa, 'tome', minuto: 1440 + 1300) # 21h40 do dia 1
      expect(estado('tome')).to eq('caido')
      expect(described_class.lista(@mapa, minuto: 1440 + 1400).first).to include(estado: 'caido', ate_a_manha: 2 * 1440 + 360)
      perto_da_porta!(col: 59, lin: 61)
      feito = described_class.socorre!(@mapa, @sobrevivente, 'tome', minuto: 2 * 1440 + 100)
      expect(feito[:morador]).to include(estado: 'morando', cama: 0, caido_em: nil)
    end

    it 'sem socorro foge na manhã e volta no dia seguinte se a vila estiver segura' do
      described_class.cai!(@mapa, 'tome', minuto: 1440 + 1300)
      de_manha = described_class.lista(@mapa, minuto: 2 * 1440 + 361).first
      expect(de_manha).to include(estado: 'fugido', volta_em: 3 * 1440 + 360)
      expect { described_class.socorre!(@mapa, @sobrevivente, 'tome', minuto: 2 * 1440 + 400) }
        .to raise_error(described_class::Recusa, 'Tomé fugiu para o mato')
      lobo!(61, 63)
      expect(described_class.lista(@mapa, minuto: 3 * 1440 + 400).first[:estado]).to eq('fugido')
      MapaBloco.where(battle_map_id: @mapa.id).each { |b| b.update!(objetos: b.objetos.reject { |o| o['tipo'] == MapaBloco::BICHO }) }
      expect(described_class.lista(@mapa, minuto: 3 * 1440 + 500).first).to include(estado: 'morando', cama: 0)
    end
  end
end
