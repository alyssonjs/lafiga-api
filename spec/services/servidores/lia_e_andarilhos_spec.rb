# frozen_string_literal: true

require 'rails_helper'

# R8, os dias 7 e 10: o moinho velho semeado pelo servidor, a Lia que pede 2 porções e chega no dia seguinte, e os andarilhos
# da trilha que viram o guarda e o companheiro.
RSpec.describe 'A Lia e os andarilhos' do # rubocop:disable RSpec/DescribeClass
  let(:vila_semeada) do
    { 'col' => 100, 'lin' => 100,
      'casas' => [{ 'col' => 98, 'lin' => 98, 'asset' => 'casa_pequena', 'porta' => { 'col' => 99, 'lin' => 99 }, 'morador' => 'tome' },
                  { 'col' => 102, 'lin' => 98, 'asset' => 'casa_pequena', 'porta' => { 'col' => 103, 'lin' => 99 }, 'morador' => 'ise' },
                  { 'col' => 106, 'lin' => 98, 'asset' => 'casa_pequena', 'porta' => { 'col' => 107, 'lin' => 99 }, 'morador' => 'bruno' }],
      'marcos' => [{ 'id' => 'marco-1', 'col' => 60, 'lin' => 100 }, { 'id' => 'marco-2', 'col' => 70, 'lin' => 100 },
                   { 'id' => 'marco-3', 'col' => 85, 'lin' => 100 }],
      'moradores' => [{ 'id' => 'tome', 'nome' => 'Tomé', 'oficio' => 'construtor', 'estado' => 'morando', 'casa' => 0, 'cama' => 0 },
                      { 'id' => 'ise', 'nome' => 'Dona Ise', 'oficio' => 'ferreira', 'estado' => 'morando', 'casa' => 1, 'cama' => 1 },
                      { 'id' => 'bruno', 'nome' => 'Bruno', 'oficio' => 'coureiro', 'estado' => 'morando', 'casa' => 2, 'cama' => 2 },
                      { 'id' => 'lia', 'nome' => 'Lia', 'oficio' => 'agricultora', 'estado' => 'escondida', 'casa' => nil, 'local' => 'moinho-velho' }] }
  end
  let(:moinho) do
    { 'id' => 'moinho-velho', 'col' => 30, 'lin' => 100, 'asset' => 'celeiro', 'colunas' => 5, 'linhas' => 5,
      'porta' => { 'col' => 32, 'lin' => 101 }, 'distancia' => 70.0, 'morador' => 'lia' }
  end

  before do
    Sobreviventes::CatalogoDaColeta.semeia!
    dono = create(:user)
    @servidor, = Servidores::Cria.call(user: dono, semente: 7)
    Vilas::Entra.call(user: dono, servidor: @servidor)
    @mapa = @servidor.mapa_em_blocos
    @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => vila_semeada, 'moinho_velho' => moinho))
    @mapa.garante_blocos!(Servidores::Recursos.blocos_do_raio(@mapa, 70, 100, 12))
    @sobrevivente = create(:sobrevivente, vila: @servidor.vila, user: dono)
  end

  def em(col, lin)
    @sobrevivente.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => col, 'lin' => lin })
  end

  def lia
    @mapa.reload.recursos.dig('vila_da_coluna', 'moradores').find { |m| m['id'] == 'lia' }
  end

  describe 'o moinho velho (semeado pelo servidor)' do
    let(:mapa_grande) { create(:battle_map, :vila, width: 200, height: 200) }

    def com_chao_seco!(alvo, bc, bl)
      grades = MapaBloco.terreno_vazio(alvo, bc, bl)['grades']
      n = Base64.strict_decode64(grades['zona']).bytesize
      grades['zona'] = Base64.strict_encode64([MapaBloco::VOCABULARIO_DAS_GRADES['zona'].index('mata')].pack('C') * n)
      MapaBlocos::Grava.call(alvo, bc: bc, bl: bl, terreno: { 'grades' => grades })
    end

    it 'nasce com a vila, longe dela (70 a 140 células), com o celeiro como peça e a Lia escondida; igual na mesma semente e uma vez só' do
      lado = (200.0 / MapaBloco::LADO).ceil - 1
      pares = (0..lado).flat_map { |bl| (0..lado).map { |bc| [bc, bl] } }
      Servidores::Recursos.guarda_a_entrada!(mapa_grande, { 'col' => 20, 'lin' => 100 })
      pares.each { |bc, bl| com_chao_seco!(mapa_grande, bc, bl) }
      Servidores::Recursos.semeia!(mapa_grande, pares)
      mapa_grande.reload
      vila = mapa_grande.recursos['vila_da_coluna']
      lugar = mapa_grande.recursos['moinho_velho']
      expect(lugar).to be_present
      expect(Math.hypot(lugar['col'] - vila['col'], lugar['lin'] - vila['lin'])).to be_between(70, 141)
      expect(lugar).to include('id' => 'moinho-velho', 'asset' => 'celeiro', 'morador' => 'lia')
      lia = vila['moradores'].find { |m| m['id'] == 'lia' }
      expect(lia).to include('oficio' => 'agricultora', 'estado' => 'escondida', 'casa' => nil)
      celeiros = mapa_grande.mapa_blocos.flat_map { |b| b.objetos.select { |o| o['peca'] == 'celeiro' } }
      expect(celeiros.map { |o| o.values_at('col', 'lin') }).to eq([lugar.values_at('col', 'lin')])
      expect(mapa_grande.mapa_blocos.flat_map { |b| b.objetos.select { |o| o['moinho_velho'] } }).to be_empty

      expect(Servidores::MoinhoVelho.semeia!(mapa_grande)).to eq(0)
      expect(mapa_grande.reload.recursos['moinho_velho']).to eq(lugar)
      expect(vila['moradores'].count { |m| m['id'] == 'lia' }).to eq(1)
    end
  end

  describe 'a Lia pede 2 porções' do
    def da_comida!(n, item: 'fruta')
      Sobreviventes::Inventario.adiciona!(@sobrevivente, item => n)
    end

    it 'recusa longe do celeiro e sem comida suficiente, sem mudar o estado' do
      em(80, 100)
      da_comida!(2)
      expect { Servidores::Moradores.alimenta!(@mapa, @sobrevivente, 'lia', minuto: 1000) }
        .to raise_error(Servidores::Moradores::Recusa, 'longe demais do celeiro')
      em(32, 102)
      Sobreviventes::Inventario.tira!(@sobrevivente, 'fruta' => 1)
      expect { Servidores::Moradores.alimenta!(@mapa, @sobrevivente, 'lia', minuto: 1000) }
        .to raise_error(Servidores::Moradores::Recusa, /2 porções/)
      expect(lia['estado']).to eq('escondida')
    end

    it 'tira as 2 porções pelo servidor, ela vira `a_caminho` e chega na manhã seguinte com cama na casa de menos gente' do
      em(32, 102)
      da_comida!(3)
      feito = Servidores::Moradores.alimenta!(@mapa, @sobrevivente, 'lia', minuto: 1000)
      expect(feito).to include(ja_estava: false, porcoes: 2, itens: { 'fruta' => 2 })
      expect(Sobreviventes::Inventario.quantidades(@sobrevivente)).to eq('fruta' => 1)
      expect(lia).to include('estado' => 'a_caminho', 'alimentada_em' => 1000, 'chega_em' => 1440 + 360)

      # antes da manhã seguinte ela ainda está a caminho; não pede de novo nem gasta mais comida
      expect(Servidores::Moradores.lista(@mapa, minuto: 1440 + 359).find { |m| m[:id] == 'lia' }).to include(estado: 'a_caminho', casa: nil)
      de_novo = Servidores::Moradores.alimenta!(@mapa, @sobrevivente, 'lia', minuto: 1100)
      expect(de_novo).to include(ja_estava: true, porcoes: 0)
      expect(Sobreviventes::Inventario.quantidades(@sobrevivente)).to eq('fruta' => 1)

      chegou = Servidores::Moradores.lista(@mapa, minuto: 1440 + 360).find { |m| m[:id] == 'lia' }
      expect(chegou).to include(estado: 'morando', cama: 0)
      expect(chegou[:casa]).to include(indice: 0, porta: { 'col' => 99, 'lin' => 99 })
      expect(lia).to include('chegou_em' => 1440 + 360)
    end

    it 'sem vaga em nenhuma casa, ela mora sem cama (cama nil)' do
      moradores = vila_semeada['moradores'].map { |m| m['id'] == 'lia' ? m : m.merge('cama' => nil) }
      cheias = (0..2).flat_map { |c| Array.new(3) { |i| { 'id' => "x#{c}#{i}", 'nome' => 'x', 'oficio' => 'x', 'estado' => 'morando', 'casa' => c, 'cama' => c } } }
      @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => vila_semeada.merge('moradores' => moradores + cheias)))
      em(32, 102)
      Sobreviventes::Inventario.adiciona!(@sobrevivente, 'fruta' => 2)
      Servidores::Moradores.alimenta!(@mapa, @sobrevivente, 'lia', minuto: 1000)
      chegou = Servidores::Moradores.lista(@mapa, minuto: 3000).find { |m| m[:id] == 'lia' }
      expect(chegou).to include(estado: 'morando', cama: nil, casa: nil)
    end
  end

  describe 'os andarilhos do dia 10' do
    before { em(70, 101) }

    it 'sem a torre, esperam a paliçada fechada e o dia 10 do grupo; só de dia e uma vez' do
      expect(Servidores::Andarilhos.chama!(@mapa, minuto: 1440 * 9 + 600)).to be(false)
      allow(Sobreviventes::Defesa).to receive(:vila_fechada?).and_return(true)
      @servidor.vila.update!(dia_da_chegada: 50)
      expect(Servidores::Andarilhos.convocados?(@mapa, 49 * 1440 + 600)).to be(false)
      expect(Servidores::Andarilhos.convocados?(@mapa, (50 + 9) * 1440 + 600)).to be(true)
      expect(Servidores::Andarilhos.chama!(@mapa, minuto: (50 + 9) * 1440 + 1300)).to be(false) # de noite não
      expect(Servidores::Andarilhos.chama!(@mapa, minuto: (50 + 9) * 1440 + 600)).to be(true)
      expect(Servidores::Andarilhos.chama!(@mapa, minuto: (50 + 9) * 1440 + 700)).to be(false)
      api = Servidores::Andarilhos.para_api(@mapa.reload)
      expect(api).to include(estado: 'na_trilha')
      expect(api[:gente].map { |g| g[:id] }).to eq(%w[guarda companheiro])
      expect(api[:gente]).to all(satisfy { |g| Math.hypot(g[:col] - 70, g[:lin] - 100) <= 6 })
    end

    it 'acolhidos, chegam sozinhos 90 min depois: um é o guarda e o outro o companheiro' do
      expect(Servidores::Andarilhos.chama!(@mapa, minuto: 5000, forcar: true)).to be(true)
      gente = Servidores::Andarilhos.para_api(@mapa.reload)[:gente]
      em(5, 5)
      expect { Servidores::Andarilhos.acolhe!(@mapa, @sobrevivente, minuto: 5010) }
        .to raise_error(Servidores::Andarilhos::Recusa, 'longe demais dos andarilhos')
      em(gente[0][:col], gente[0][:lin] + 1)
      primeiro = Servidores::Andarilhos.acolhe!(@mapa, @sobrevivente, minuto: 5010)
      expect(primeiro[:ja_estava]).to be(false)
      expect(Servidores::Andarilhos.acolhe!(@mapa, @sobrevivente, minuto: 5011)[:ja_estava]).to be(true)

      no_caminho = Servidores::Moradores.lista(@mapa, minuto: 5099).select { |m| %w[guarda companheiro].include?(m[:id]) }
      expect(no_caminho.map { |m| [m[:id], m[:estado], m[:chega_em]] }).to eq([['guarda', 'a_caminho', 5100], ['companheiro', 'a_caminho', 5100]])
      na_vila = Servidores::Moradores.lista(@mapa, minuto: 5100).select { |m| %w[guarda companheiro].include?(m[:id]) }
      expect(na_vila.map { |m| [m[:id], m[:oficio], m[:estado], m[:casa]] }).to eq([['guarda', 'guarda', 'morando', nil], ['companheiro', 'companheiro', 'morando', nil]])
    end
  end
end
