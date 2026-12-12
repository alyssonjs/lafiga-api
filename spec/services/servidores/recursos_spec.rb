# frozen_string_literal: true

require 'rails_helper'

# DD-154: o servidor semeia os coletáveis do bloco uma vez, quando o chão chega; a clareira da entrada ganha o mínimo
RSpec.describe Servidores::Recursos do
  let(:mapa) { create(:battle_map, :vila) }

  # o bloco com o chão todo de uma zona e a água numa faixa (as linhas 0 a 9)
  def com_chao!(alvo, bc, bl, zona:)
    grades = MapaBloco.terreno_vazio(alvo, bc, bl)['grades']
    n = Base64.strict_decode64(grades['zona']).bytesize
    colunas = [MapaBloco::LADO, alvo.width - bc * MapaBloco::LADO].min
    grades['zona'] = Base64.strict_encode64([MapaBloco::VOCABULARIO_DAS_GRADES['zona'].index(zona)].pack('C') * n)
    agua = Array.new(n) { |i| i / colunas < 10 ? MapaBloco::VOCABULARIO_DAS_GRADES['agua'].index('rio') : 0 }
    grades['agua'] = Base64.strict_encode64(agua.pack('C*'))
    MapaBlocos::Grava.call(alvo, bc: bc, bl: bl, terreno: { 'grades' => grades })
  end

  def coletaveis(alvo, bc, bl)
    alvo.mapa_blocos.find_by(bc: bc, bl: bl).objetos.select { |o| o['tipo'] == MapaBloco::COLETAVEL }
  end

  it 'a mata ganha os coletáveis pela densidade, fora da água, iguais na mesma semente, e uma vez só' do
    com_chao!(mapa, 0, 0, zona: 'mata')
    expect(described_class.semeia!(mapa, [[0, 0]])).to be_between(15, 25)
    postos = coletaveis(mapa, 0, 0)
    expect(postos.map { |o| o['coletavel'] }.uniq).to match_array(%w[galhos_no_chao pedras_soltas arbusto arbusto_de_frutas tronco_caido])
    expect(postos.map { |o| o['lin'] }.min).to be >= 10
    expect(mapa.mapa_blocos.find_by(bc: 0, bl: 0).recursos_versao).to eq(described_class::VERSAO)

    expect(described_class.semeia!(mapa, [[0, 0]])).to eq(0)
    outro = create(:battle_map, :vila)
    com_chao!(outro, 0, 0, zona: 'mata')
    described_class.semeia!(outro, [[0, 0]])
    expect(coletaveis(outro, 0, 0)).to eq(postos)
  end

  it 'semeia dois cervos e três coelhos nos anéis uma vez' do
    described_class.guarda_a_entrada!(mapa, { 'col' => 50, 'lin' => 50 })
    pares = (0..2).flat_map { |bl| (0..2).map { |bc| [bc, bl] } }
    pares.each { |bc, bl| com_chao!(mapa, bc, bl, zona: 'moldura') }
    described_class.semeia!(mapa, pares)
    bichos = mapa.mapa_blocos.flat_map { |bloco| bloco.objetos.select { |o| o['tipo'] == MapaBloco::BICHO } }
    expect(bichos.map { |o| o['especie'] }.tally).to eq('cervo' => 2, 'coelho' => 3)
    expect(bichos).to all(satisfy do |o|
      anel = Sobreviventes::Caca::ANEL.fetch(o['especie'])
      ((o['col'] - 50)**2 + (o['lin'] - 50)**2).between?(anel['de_cel']**2, anel['ate_cel']**2)
    end)
    expect(mapa.reload.recursos['bichos_semeados']).to eq(%w[cervo coelho])
    toca = mapa.recursos.fetch('toca')
    distancia2 = (toca['col'] - 50)**2 + (toca['lin'] - 50)**2
    expect(distancia2).to be_between(60**2, 90**2)
    expect(described_class.semeia!(mapa, pares)).to eq(0)
    expect(mapa.reload.recursos['toca']).to eq(toca)
  end

  it 'o mapa semeado antes da lista (só o cervo) ganha só os coelhos' do
    described_class.guarda_a_entrada!(mapa, { 'col' => 50, 'lin' => 50 })
    pares = (0..2).flat_map { |bl| (0..2).map { |bc| [bc, bl] } }
    pares.each { |bc, bl| com_chao!(mapa, bc, bl, zona: 'moldura') }
    mapa.update!(recursos: mapa.recursos.merge('bichos_versao' => 1))
    described_class.semeia!(mapa, pares)
    bichos = mapa.mapa_blocos.flat_map { |bloco| bloco.objetos.select { |o| o['tipo'] == MapaBloco::BICHO } }
    expect(bichos.map { |o| o['especie'] }).to eq(%w[coelho coelho coelho])
    expect(mapa.reload.recursos['toca']).to include('col', 'lin')
  end

  it 'a clareira da entrada recebe o mínimo quando todos os blocos do raio têm chão' do
    described_class.guarda_a_entrada!(mapa, { 'col' => 45, 'lin' => 20 })
    com_chao!(mapa, 0, 0, zona: 'moldura')
    expect(described_class.semeia!(mapa, [[0, 0]])).to eq(0)

    com_chao!(mapa, 1, 0, zona: 'moldura')
    minimo = described_class::CLAREIRA['minimo']
    expect(described_class.semeia!(mapa, [[1, 0]])).to eq(minimo.values.sum)
    todos = coletaveis(mapa, 0, 0) + coletaveis(mapa, 1, 0)
    expect(todos.group_by { |o| o['coletavel'] }.transform_values(&:size)).to eq(minimo)
    expect(todos).to all(satisfy { |o| (o['col'] - 45)**2 + (o['lin'] - 20)**2 <= 15**2 && o['lin'] >= 10 })
    expect(mapa.reload.recursos).to include('clareira_versao' => described_class::VERSAO)
    expect(described_class.semeia!(mapa, [[0, 0], [1, 0]])).to eq(0)
  end

  # R2 (DD-188): a vila da coluna — 200×200 (5×5 blocos), a entrada junto da borda esquerda, o chão seco e livre
  describe 'a vila da coluna' do
    let(:mapa) { create(:battle_map, :vila, width: 200, height: 200) }
    let(:pares) { (0..4).flat_map { |bl| (0..4).map { |bc| [bc, bl] } } }

    def com_chao_seco!(alvo, bc, bl)
      grades = MapaBloco.terreno_vazio(alvo, bc, bl)['grades']
      n = Base64.strict_decode64(grades['zona']).bytesize
      grades['zona'] = Base64.strict_encode64([MapaBloco::VOCABULARIO_DAS_GRADES['zona'].index('mata')].pack('C') * n)
      MapaBlocos::Grava.call(alvo, bc: bc, bl: bl, terreno: { 'grades' => grades })
    end

    def pronto!(alvo, quais)
      described_class.guarda_a_entrada!(alvo, { 'col' => 20, 'lin' => 100 })
      quais.each { |bc, bl| com_chao_seco!(alvo, bc, bl) }
      described_class.semeia!(alvo, quais)
      alvo.reload.recursos['vila_da_coluna']
    end

    def objetos(alvo, tipo)
      alvo.mapa_blocos.flat_map { |b| b.objetos.select { |o| o['tipo'] == tipo } }
    end

    it 'semeia uma vez, a leste, com 3 casas-abrigo, 3 marcos, 3 moradores e 3 lobos' do
      vila = pronto!(mapa, pares)
      distancia = Math.hypot(vila['col'] - 20, vila['lin'] - 100)
      expect(distancia).to be_between(60, 120)
      expect(Math.atan2(vila['lin'] - 100, vila['col'] - 20).abs * 180 / Math::PI).to be <= 45
      expect(vila['casas'].map { |c| c.values_at('asset', 'morador') }).to eq(
        [%w[casa_com_chamine_pequena tome], %w[casa_com_chamine_pequena ise], %w[casa_com_chamine_pequena bruno]],
      )
      expect(vila['moradores'].map { |m| m.values_at('id', 'nome', 'oficio', 'estado', 'casa') }).to eq(
        [['tome', 'Tomé', 'construtor', 'trancado', 0], ['ise', 'Dona Ise', 'ferreira', 'trancado', 1],
         ['bruno', 'Bruno', 'coureiro', 'trancado', 2], ['lia', 'Lia', 'agricultora', 'escondida', nil]],
      )
      casas = objetos(mapa, MapaBloco::PECA).select { |o| o['peca'] == 'casa' }
      expect(casas.map { |o| o.values_at('col', 'lin') }).to match_array(vila['casas'].map { |c| c.values_at('col', 'lin') })
      expect(casas).to all(include('lugares' => 3, 'faixas' => 2, 'colunas' => 4, 'linhas' => 4))
      expect(Sobreviventes::Acampamento.send(:alpendre?, casas.first)).to be(true)

      expect(vila['marcos'].map { |m| m['id'] }).to eq(%w[marco-1 marco-2 marco-3])
      expect(objetos(mapa, MapaBloco::PECA).select { |o| o['peca'] == 'marco' }.map { |o| o.values_at('col', 'lin') })
        .to match_array(vila['marcos'].map { |m| m.values_at('col', 'lin') })
      expect(Math.hypot(vila['marcos'][0]['col'] - 20, vila['marcos'][0]['lin'] - 100)).to be_between(18, 22)

      lobos = objetos(mapa, MapaBloco::BICHO).select { |o| o['vila_da_coluna'] }
      perto = lobos.map { |l| Math.hypot(l['col'] - vila['col'], l['lin'] - vila['lin']) }.sort
      expect(lobos.map { |l| l['especie'] }.uniq).to eq(%w[lobo])
      expect(perto.first(2)).to all(be <= 8)
      expect(perto.last).to be_between(15, 25)
      expect(Sobreviventes::Matilha.send(:lobos_do_mapa, mapa)).to be_empty

      expect(described_class.semeia_a_vila_da_coluna!(mapa)).to eq(0)
      expect(mapa.reload.recursos['vila_da_coluna']).to eq(vila)
      expect(objetos(mapa, MapaBloco::PECA).count { |o| o['peca'] == 'casa' }).to eq(3)
    end

    it 'é igual na mesma semente e espera os blocos do raio' do
      vila = pronto!(mapa, pares)
      outro = create(:battle_map, :vila, width: 200, height: 200)
      expect(pronto!(outro, pares - [[2, 2]])).to be_nil
      com_chao_seco!(outro, 2, 2)
      described_class.semeia!(outro, [[2, 2]])
      expect(outro.reload.recursos['vila_da_coluna']).to eq(vila)
    end
  end
end
