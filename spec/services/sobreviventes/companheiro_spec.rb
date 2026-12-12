# frozen_string_literal: true

require 'rails_helper'

# O companheiro (R8, dia 10): "Seguir" e "Ficar", um por vez para o grupo, a luta contra o lobo, os 10 kg e a retirada a 20% dos PV.
RSpec.describe Sobreviventes::Companheiro do
  let(:inicio) { Time.utc(2026, 10, 20, 12) }
  let(:vila_semeada) do
    { 'col' => 100, 'lin' => 100, 'casas' => [], 'marcos' => [],
      'moradores' => [{ 'id' => 'companheiro', 'nome' => 'Fidel', 'oficio' => 'companheiro', 'estado' => 'morando', 'casa' => nil }] }
  end

  before do
    dono = create(:user)
    @servidor, = Servidores::Cria.call(user: dono, semente: 7)
    Vilas::Entra.call(user: dono, servidor: @servidor)
    @mapa = @servidor.mapa_em_blocos
    @mundo = @servidor.mundo
    @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => vila_semeada))
    @mapa.garante_blocos!(Servidores::Recursos.blocos_do_raio(@mapa, 100, 100, 24))
    @ana = create(:sobrevivente, vila: @servidor.vila, user: dono, nome: 'Ana', pv: 40, pv_max: 40)
    @beto = create(:sobrevivente, vila: @servidor.vila, user: create(:user), nome: 'Beto', pv: 40, pv_max: 40)
    [@ana, @beto].each { |s| s.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => 101, 'lin' => 101 }, batimento_em: Time.current) }
  end

  def registro
    @mapa.reload.recursos['companheiro']
  end

  describe 'as duas ordens' do
    it 'Seguir guarda quem o tem; outro jogador pedindo Seguir recebe a recusa com o nome de quem já o tem' do
      feito = described_class.seguir!(@mapa, @ana, minuto: 100)
      expect(feito).to include(ja_estava: false)
      expect(feito[:companheiro]).to include(estado: 'segue', segue: { id: @ana.id, nome: 'Ana' }, carga_g: 10_000)
      expect(described_class.seguir!(@mapa, @ana, minuto: 101)[:ja_estava]).to be(true)

      expect { described_class.seguir!(@mapa, @beto, minuto: 102) }.to raise_error(described_class::Recusa, 'Fidel está com Ana')
      expect { described_class.ficar!(@mapa, @beto, minuto: 103) }.to raise_error(described_class::Recusa, 'Fidel está com Ana')
      expect(registro).to include('estado' => 'segue', 'segue' => @ana.id)
    end

    it 'Ficar volta à ronda e libera o companheiro para o outro jogador' do
      described_class.seguir!(@mapa, @ana, minuto: 100)
      expect(described_class.ficar!(@mapa, @ana, minuto: 110)[:companheiro]).to include(estado: 'ronda', segue: nil, carga_g: 0)
      expect(described_class.seguir!(@mapa, @beto, minuto: 120)[:companheiro][:segue]).to include(nome: 'Beto')
    end

    it 'se o dono saiu (offline), o companheiro é solto na hora para o outro; longe da vila ou chegando ainda, recusa' do
      described_class.seguir!(@mapa, @ana, minuto: 100)
      @ana.update!(batimento_em: Time.current - 10.minutes)
      expect(described_class.seguir!(@mapa, @beto, minuto: 120)[:companheiro][:segue]).to include(nome: 'Beto')

      @beto.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => 10, 'lin' => 10 })
      expect { described_class.seguir!(@mapa, @beto, minuto: 121) }.to raise_error(described_class::Recusa, 'longe demais do companheiro')
      moradores = vila_semeada['moradores'].map { |m| m.merge('estado' => 'a_caminho') }
      @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => vila_semeada.merge('moradores' => moradores)))
      @beto.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => 101, 'lin' => 101 })
      expect { described_class.seguir!(@mapa, @ana, minuto: 122) }.to raise_error(described_class::Recusa, /ainda não chegou/)
    end
  end

  describe 'a carga de 10 kg' do
    it 'só o dono ganha os 10 kg na carga máxima; ao ficar, volta ao normal' do
      base = Sobreviventes::Inventario.para_api(@ana)[:carga_max_g]
      described_class.seguir!(@mapa, @ana, minuto: 100)
      expect(Sobreviventes::Inventario.para_api(@ana)[:carga_max_g]).to eq(base + 10_000)
      expect(Sobreviventes::Inventario.para_api(@beto)[:carga_max_g]).to eq(base)
      described_class.ficar!(@mapa, @ana, minuto: 101)
      expect(Sobreviventes::Inventario.para_api(@ana)[:carga_max_g]).to eq(base)
    end
  end

  describe 'o tique: luta e retirada' do
    before do
      described_class.seguir!(@mapa, @ana, minuto: 100)
      # o d20 bate 15 e o dado de dano sai 4 (a mordida do lobo no companheiro e o golpe dele com o mesmo dado)
      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original { |_o, lados| lados == 20 ? 15 : 4 }
    end

    def lobo!(col, lin)
      Sobreviventes::CacaNoMundo.poe!(@mapa, col: col, lin: lin, especie: 'lobo')
    end

    def lobos
      @mapa.mapa_blocos.flat_map { |b| b.objetos.select { |o| o['tipo'] == MapaBloco::BICHO } }
    end

    it 'o lobo a 2 células do dono apanha do companheiro (+4 contra a CA 13, 1d8+2) e a posição dele acompanha o dono' do
      lobo!(103, 101)
      pv = lobos.first['pv']
      agora = Time.current
      @ana.update!(batimento_em: agora)
      expect(described_class.tique_no_mapa!(@mapa.reload, agora: agora)).to be(true)
      expect(lobos.first['pv']).to be < pv
      expect(registro).to include('col' => 101, 'lin' => 101, 'estado' => 'segue')
    end

    it 'o lobo longe do dono não é atacado' do
      lobo!(120, 120)
      pv = lobos.first['pv']
      @ana.update!(batimento_em: Time.current)
      described_class.tique_no_mapa!(@mapa.reload, agora: Time.current)
      expect(lobos.first['pv']).to eq(pv)
    end

    it 'a 20% dos PV ele volta para a vila e descansa até o amanhecer (Seguir recusado, depois cura cheio)' do
      @mapa.update!(recursos: @mapa.recursos.merge('companheiro' => registro.merge('pv' => 5)))
      lobo!(102, 101)
      agora = Time.current
      @ana.update!(batimento_em: agora)
      described_class.tique_no_mapa!(@mapa.reload, agora: agora)
      expect(registro).to include('estado' => 'volta', 'pv' => 1)
      expect(registro).not_to include('segue')
      expect { described_class.seguir!(@mapa, @ana, minuto: 100) }.to raise_error(described_class::Recusa, /descansa até o amanhecer/)

      depois = registro['cura_em']
      described_class.resolve!(@mapa.reload, depois)
      expect(registro).to include('estado' => 'ronda', 'pv' => 18)
    end

    it 'se o dono sai (offline), ele para de seguir' do
      @ana.update!(batimento_em: Time.current - 10.minutes)
      expect(described_class.tique_no_mapa!(@mapa.reload, agora: Time.current)).to be(true)
      expect(registro).to include('estado' => 'ronda')
      expect(registro).not_to include('segue')
    end
  end
end
