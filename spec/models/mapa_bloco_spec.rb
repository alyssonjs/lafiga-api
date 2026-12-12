# frozen_string_literal: true

require 'rails_helper'

# Um BLOCO do mapa da vila (L1.2; o formato 2 de 10/10, o gerador v3 da J3): 40×40 células, as GRADES do mundo em base64
# (o chão nos vértices; a zona, a água, o nível, a via e a colisão nas células) e os objetos esparsos que moram nele
# (cada um num bloco só, pelo pé). O contrato é semântico: o vocabulário do mundo, nada da arte.
RSpec.describe MapaBloco do
  let(:mapa) { create(:battle_map, :vila) } # 100×100: blocos de 40, 40 e 20

  # as grades do bloco (bc, bl), todas zeradas, com as trocas pedidas (bytes crus por grade)
  def grades(bc = 0, bl = 0, **trocas)
    base = MapaBloco.terreno_vazio(mapa, bc, bl)['grades']
    base.merge(trocas.transform_keys(&:to_s).transform_values { |bytes| Base64.strict_encode64(bytes) })
  end

  def bloco(bc: 0, bl: 0, terreno: nil, objetos: [])
    build(:mapa_bloco, battle_map: mapa, bc: bc, bl: bl, terreno: terreno || { 'grades' => grades(bc, bl) }, objetos: objetos)
  end

  def erro_do_terreno(terreno, bc: 0, bl: 0)
    b = bloco(bc: bc, bl: bl, terreno: terreno)
    b.valid?
    b.errors[:terreno].join
  end

  def arvore(col, lin, id: "arvore-#{col}-#{lin}", especie: 'carvalho')
    { 'id' => id, 'tipo' => 'arvore', 'especie' => especie, 'col' => col, 'lin' => lin }
  end

  def construcao(construcao, col, lin, **resto)
    { 'id' => "construcao-#{construcao}-#{col}-#{lin}", 'tipo' => 'construcao', 'construcao' => construcao, 'col' => col,
      'lin' => lin, 'colunas' => 4, 'linhas' => 3, 'bloqueia' => true }.merge(resto.transform_keys(&:to_s))
  end

  def erro_dos_objetos(*objetos)
    b = bloco(objetos: objetos)
    b.valid?
    b.errors[:objetos].join
  end

  it 'lê o formato compartilhado com o front (o 2)' do
    expect(described_class::VERSAO_DO_FORMATO).to eq(2)
    expect(described_class::LADO).to eq(40)
    expect(described_class::CHAO).to include('grama', 'terra', 'agua_funda', 'rocha')
    expect(described_class::NOMES_DAS_GRADES).to contain_exactly('chao', 'zona', 'agua', 'via', 'colisao', 'nivel')
    expect(described_class::ESPECIES).to include('anciao', 'carvalho', 'jovem', 'pinheiro')
    expect(described_class::VOCABULARIO.dig('construcao', 'construcao')).to include('casa', 'ponte', 'tenda')
    expect(described_class::FALESIA).to eq(128)
  end

  it 'o bloco da borda é menor: as células que sobram do mapa' do
    expect(bloco(bc: 0, bl: 0)).to have_attributes(colunas: 40, linhas: 40)
    expect(bloco(bc: 2, bl: 0)).to have_attributes(colunas: 20, linhas: 40)
    expect(bloco(bc: 2, bl: 2)).to have_attributes(colunas: 20, linhas: 20)
  end

  it 'aceita o bloco com as grades do tamanho certo e os objetos do seu pé' do
    expect(bloco).to be_valid
    expect(bloco(bc: 2, bl: 2, objetos: [arvore(85, 99, especie: 'anciao')])).to be_valid
  end

  it 'recusa bloco fora do mapa' do
    expect(bloco(bc: 3, bl: 0)).not_to be_valid
    expect(bloco(bc: 0, bl: -1)).not_to be_valid
  end

  describe 'o terreno' do
    it 'recusa o formato 1 (as camadas de bits do Terrain.xml)' do
      expect(erro_do_terreno({ 'camadas' => { 'Grass' => 'AA==' } })).to include('grades')
    end

    it 'recusa grade que falta e grade desconhecida' do
      expect(erro_do_terreno({ 'grades' => grades.except('via') })).to include('faltam as grades via')
      expect(erro_do_terreno({ 'grades' => grades.merge('lava' => 'AA==') })).to include('grade desconhecida: lava')
    end

    it 'o chão é dos vértices e as outras grades, das células; o bloco da borda tem menos' do
      expect(erro_do_terreno({ 'grades' => grades(chao: "\x00".b * (40 * 40)) })).to include('a grade chao deve ter 1681 bytes')
      expect(erro_do_terreno({ 'grades' => grades(2, 2, zona: "\x00".b * (40 * 40)) }, bc: 2, bl: 2)).to include('a grade zona deve ter 400 bytes')
    end

    it 'recusa grade que não é base64' do
      expect(erro_do_terreno({ 'grades' => grades.merge('agua' => '%%%') })).to include('a grade agua não é base64')
    end

    it 'todo código dentro do vocabulário da grade' do
      expect(erro_do_terreno({ 'grades' => grades(chao: "\x07".b * 1681) })).to eq('')
      expect(erro_do_terreno({ 'grades' => grades(chao: "\x08".b * 1681) })).to include('a grade chao tem o código 8')
      expect(erro_do_terreno({ 'grades' => grades(zona: "\x09".b * 1600) })).to include('a grade zona tem o código 9')
      expect(erro_do_terreno({ 'grades' => grades(colisao: "\x05".b * 1600) })).to include('a grade colisao tem o código 5')
    end

    it 'o nível vai de 0 a 3, com o bit da falésia' do
      expect(erro_do_terreno({ 'grades' => grades(nivel: (3 | 128).chr.b * 1600) })).to eq('')
      expect(erro_do_terreno({ 'grades' => grades(nivel: "\x04".b * 1600) })).to include('a grade nivel tem o valor 4')
    end
  end

  describe 'os objetos' do
    it 'cada um mora no bloco do seu pé' do
      expect(bloco(objetos: [arvore(39, 39)])).to be_valid
      expect(bloco(objetos: [arvore(40, 0)])).not_to be_valid
    end

    it 'a construção mora no bloco do seu pé (o canto de baixo, à esquerda da pegada)' do
      expect(bloco(objetos: [construcao('casa', 37, 39)])).to be_valid
      expect(bloco(objetos: [construcao('casa', 37, 40)])).not_to be_valid
    end

    it 'recusa tipo desconhecido (o carimbo era do formato 1), id repetido e campo que falta' do
      expect(erro_dos_objetos(arvore(1, 1).merge('tipo' => 'carimbo'))).to include('tipo desconhecido: carimbo')
      expect(erro_dos_objetos(arvore(1, 1, id: 'x'), arvore(2, 2, id: 'x'))).to include('id repetido')
      expect(erro_dos_objetos(arvore(1, 1).except('lin'))).to include('falta lin')
    end

    it 'cada tipo no vocabulário do mundo' do
      expect(erro_dos_objetos(arvore(1, 1, especie: 'baobá'))).to include('especie fora do vocabulário')
      expect(erro_dos_objetos({ 'id' => 'p', 'tipo' => 'pedra', 'porte' => 'enorme', 'col' => 1, 'lin' => 1 })).to include('porte fora do vocabulário')
      expect(erro_dos_objetos({ 'id' => 'r', 'tipo' => 'recurso', 'recurso' => 'ouro', 'col' => 1, 'lin' => 1, 'raio' => 2 })).to include('recurso fora do vocabulário')
      expect(erro_dos_objetos({ 'id' => 'b', 'tipo' => 'animal', 'especie' => 'dragao', 'col' => 1, 'lin' => 1, 'quantos' => 1, 'raio' => 3 })).to include('especie fora do vocabulário')
      expect(erro_dos_objetos(construcao('castelo', 3, 3))).to include('construcao fora do vocabulário')
      expect(erro_dos_objetos({ 'id' => 'l', 'tipo' => 'lugar', 'lugar' => 'cidade', 'nome' => 'X', 'col' => 1, 'lin' => 1, 'raio' => 4 })).to include('lugar fora do vocabulário')
    end

    it 'o recurso: o estoque e a regeneração a partir de 0, o minério do vocabulário' do
      veio = { 'id' => 'v', 'tipo' => 'recurso', 'recurso' => 'veio', 'col' => 1, 'lin' => 1, 'raio' => 2, 'estoque' => 200, 'minerio' => 'ferro' }
      expect(erro_dos_objetos(veio)).to eq('')
      expect(erro_dos_objetos(veio.merge('estoque' => -1))).to include('estoque')
      expect(erro_dos_objetos(veio.merge('minerio' => 'mithril'))).to include('minério fora do vocabulário')
    end

    it 'a construção: a pegada de 1 a 40, se bloqueia, a frente' do
      expect(erro_dos_objetos(construcao('casa', 3, 3, frente: 's'))).to eq('')
      expect(erro_dos_objetos(construcao('casa', 3, 3, colunas: 0))).to include('colunas')
      expect(erro_dos_objetos(construcao('casa', 3, 3, linhas: 41))).to include('linhas')
      expect(erro_dos_objetos(construcao('casa', 3, 3, bloqueia: 'sim'))).to include('bloqueia')
      expect(erro_dos_objetos(construcao('casa', 3, 3, frente: 'cima'))).to include('frente')
    end

    it 'o lugar tem nome' do
      lugar = { 'id' => 'lugar-ponte', 'tipo' => 'lugar', 'lugar' => 'ponte', 'nome' => 'A ponte', 'col' => 1, 'lin' => 1, 'raio' => 4 }
      expect(erro_dos_objetos(lugar)).to eq('')
      expect(erro_dos_objetos(lugar.merge('nome' => ''))).to include('nome')
    end

    it 'nada da arte no bloco (nenhum PNG no estado do mundo)' do
      expect(erro_dos_objetos(arvore(1, 1).merge('variante' => 'redonda'))).to include('variante é da arte')
      expect(erro_dos_objetos(construcao('casa', 3, 3).merge('folha' => 'casa', 'ret' => { 'x' => 0 }))).to include('folha, ret é da arte')
    end

    it 'recusa mais objetos que o teto' do
      muitos = Array.new(described_class::MAX_OBJETOS + 1) { |i| arvore(i % 40, (i / 40) % 40, id: "a#{i}") }
      expect(bloco(objetos: muitos)).not_to be_valid
    end
  end

  it 'a janela devolve os blocos em volta, cortados na borda do mapa, em ordem' do
    (0..2).each { |bl| (0..2).each { |bc| create(:mapa_bloco, battle_map: mapa, bc: bc, bl: bl) } }

    expect(mapa.mapa_blocos.na_janela(1, 1, 1).map { |b| [b.bc, b.bl] })
      .to eq([[0, 0], [1, 0], [2, 0], [0, 1], [1, 1], [2, 1], [0, 2], [1, 2], [2, 2]])
    expect(mapa.mapa_blocos.na_janela(0, 0, 1).count).to eq(4)
    expect(mapa.mapa_blocos.na_janela(2, 2, 0).map { |b| [b.bc, b.bl] }).to eq([[2, 2]])
  end

  it 'um bloco por lugar do mapa' do
    create(:mapa_bloco, battle_map: mapa, bc: 1, bl: 1)

    expect(bloco(bc: 1, bl: 1)).not_to be_valid
  end
end
