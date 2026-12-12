# frozen_string_literal: true

require 'rails_helper'

# A onda da 1ª defesa (R5, DD-188): não vem sem a paliçada fechada, o tamanho pelos online, a paliçada que segura, a vitória
# (grava `primeira_defesa_em`, as peles vão para o Bruno) e a derrota (quebra 1 trecho, 1 morador cai, a onda volta).
RSpec.describe Sobreviventes::Defesa do
  let(:inicio) { Time.utc(2026, 10, 20, 12) }
  # 22h do dia 181 (o relógio do mundo): a hora em que a onda chega
  let(:vinte_e_duas) { 181 * 1440 + 22 * 60 }
  let(:vila_semeada) do
    { 'col' => 60, 'lin' => 60,
      'casas' => [{ 'col' => 56, 'lin' => 58, 'asset' => 'casa_pequena', 'porta' => { 'col' => 57, 'lin' => 59 }, 'morador' => 'tome' },
                  { 'col' => 62, 'lin' => 58, 'asset' => 'casa_pequena', 'porta' => { 'col' => 63, 'lin' => 59 }, 'morador' => 'ise' },
                  { 'col' => 66, 'lin' => 58, 'asset' => 'cabana_de_tora', 'porta' => { 'col' => 67, 'lin' => 59 }, 'morador' => 'bruno' }],
      'marcos' => [],
      'moradores' => [{ 'id' => 'tome', 'nome' => 'Tomé', 'oficio' => 'construtor', 'estado' => 'morando', 'casa' => 0 },
                      { 'id' => 'ise', 'nome' => 'Dona Ise', 'oficio' => 'ferreira', 'estado' => 'morando', 'casa' => 1 },
                      { 'id' => 'bruno', 'nome' => 'Bruno', 'oficio' => 'coureiro', 'estado' => 'morando', 'casa' => 2 }] }
  end

  before do
    dono = create(:user)
    @servidor, = Servidores::Cria.call(user: dono, semente: 7)
    Vilas::Entra.call(user: dono, servidor: @servidor)
    @mapa = @servidor.mapa_em_blocos
    @mundo = @servidor.mundo
    @mundo.update!(epoca_em: inicio, minuto_na_epoca: vinte_e_duas)
    @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => vila_semeada))
    @mapa.garante_blocos!(Servidores::Recursos.blocos_do_raio(@mapa, 60, 60, described_class::RAIO))
    @sobrevivente = create(:sobrevivente, vila: @servidor.vila, user: dono, pv: 40, pv_max: 40)
    @sobrevivente.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => 60, 'lin' => 60, 'dia_da_chegada' => 180 })
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original { |_o, lados| lados == 20 ? 14 : 1 }
  end

  def trecho(col, lin)
    { 'id' => "peca-trecho-#{col}-#{lin}", 'tipo' => 'peca', 'peca' => 'trecho_de_palicada', 'col' => col, 'lin' => lin }
  end

  # o quadrado fechado a 10 células do centro da vila
  def fecha_a_palicada!
    anel = (-10..10).flat_map { |d| [[-10, d], [10, d], [d, -10], [d, 10]] }.uniq.map { |dc, dl| trecho(60 + dc, 60 + dl) }
    bloco = @mapa.mapa_blocos.find_by!(bc: 1, bl: 1)
    Sobreviventes::CacaNoMundo.grava!(bloco, bloco.objetos + anel, nil)
  end

  # o tique `segundos` reais depois do início, com o jogador online
  def tique(segundos)
    agora = inicio + segundos.seconds
    @sobrevivente.update!(batimento_em: agora)
    described_class.tique!(agora: agora)
    @mapa.reload
  end

  def lobos
    @mapa.mapa_blocos.flat_map(&:objetos).select { |o| o['tipo'] == 'bicho' && o['onda'] }
  end

  def vila
    @mapa.reload.recursos['vila_da_coluna']
  end

  it 'a onda não vem sem a paliçada fechada; com ela, 1 online traz 2 lobos, 1 por noite' do
    tique(0)
    expect(@mapa.recursos['onda']).to be_nil
    expect(described_class.para_api(@mapa)).to include(estado: 'aguardando', primeira_defesa_em: nil)

    fecha_a_palicada!
    tique(5)
    expect(@mapa.recursos['onda']).to include('online' => 1)
    expect(lobos.size).to eq(2)
    expect(lobos).to all(include('especie' => 'lobo', 'onda' => true))
    expect(lobos.none? { |l| l['lider'] }).to be(true)
    expect(Sobreviventes::Matilha.lobos_do_mapa(@mapa)).to be_empty # a matilha não conta a onda
    expect(described_class.para_api(@mapa)[:estado]).to eq('em_curso')
    tique(10)
    expect(vila['ondas']).to eq(1)
  end

  it 'o tamanho segue os online: 1 → 2 lobos; 2 → 2 + líder; 3 ou mais → 3 + líder (15 PV)' do
    expect(described_class.tamanho(1)).to eq(lobos: 2, lider: false)
    expect(described_class.tamanho(2)).to eq(lobos: 2, lider: true)
    expect(described_class.tamanho(3)).to eq(lobos: 3, lider: true)
    expect(described_class.tamanho(5)).to eq(lobos: 3, lider: true)

    fecha_a_palicada!
    2.times do |i|
      outro = create(:sobrevivente, vila: @servidor.vila, user: create(:user), nome: "Extra#{i}")
      outro.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => 61 + i, 'lin' => 60, 'dia_da_chegada' => 180 },
                    batimento_em: inicio)
    end
    tique(0)
    expect(lobos.size).to eq(4)
    expect(lobos.count { |l| l['lider'] }).to eq(1)
    expect(lobos.find { |l| l['lider'] }).to include('pv' => 15, 'pv_max' => 15)
  end

  it 'a paliçada fechada segura a onda: ninguém entra nem morde' do
    fecha_a_palicada!
    tique(0)
    (1..8).each { |i| tique(i * 5) }
    dentro = lobos.select { |l| Sobreviventes::Caca.distancia(l['col'], l['lin'], 60, 60) < 10 }
    expect(dentro).to be_empty
    # e eles chegaram: rente à paliçada, não parados na mata
    expect(lobos.map { |l| Sobreviventes::Caca.distancia(l['col'], l['lin'], 60, 60) }.min).to be <= 12
    expect(@sobrevivente.reload.pv).to eq(40)
    expect(described_class.para_api(@mapa)[:estado]).to eq('em_curso')
  end

  it 'sem paliçada (a onda que volta) os lobos chegam e mordem' do
    vila_atual = vila
    @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => vila_atual.merge('ultima_perdida_em' => 1)))
    tique(0)
    expect(lobos.size).to eq(2)
    (1..10).each { |i| tique(i * 5) }
    expect(@sobrevivente.reload.pv).to be < 40
    expect(lobos.map { |l| l.dig('mordida', 'alvo') }.compact).to include(@sobrevivente.id)
  end

  it 'o portão ABERTO deixa a onda entrar; o fechado não' do
    fecha_a_palicada!
    bloco = @mapa.mapa_blocos.find_by!(bc: 1, bl: 1)
    portoes = [[50, 60], [70, 60], [60, 50], [60, 70]]
    objetos = bloco.objetos.map do |o|
      portoes.include?([o['col'], o['lin']]) ? o.merge('peca' => 'portao_da_palicada', 'aberto' => true) : o
    end
    Sobreviventes::CacaNoMundo.grava!(bloco, objetos, nil)
    expect(Sobreviventes::Palicada.da_vila(@mapa)[:fechado]).to be(true)
    tique(0)
    (1..14).each { |i| tique(i * 5) }
    expect(@sobrevivente.reload.pv).to be < 40
  end

  it 'a vitória grava primeira_defesa_em e dá as peles dos abatidos ao Bruno; a onda não volta' do
    fecha_a_palicada!
    tique(0)
    @mapa.mapa_blocos.each do |b|
      Sobreviventes::CacaNoMundo.grava!(b, b.objetos.map { |o| o['onda'] ? o.merge('estado' => 'abatido', 'pv' => 0) : o }, nil) if b.objetos.any? { |o| o['onda'] }
    end
    tique(5)
    expect(vila['primeira_defesa_em']).to be_a(Integer)
    expect(@mapa.recursos['onda']).to be_nil
    expect(vila['moradores'].find { |m| m['id'] == 'bruno' }['peles']).to eq(2)
    expect(described_class.para_api(@mapa)).to include(estado: 'vencida')
    # um dia depois, na hora, a vitória segue valendo e nada nasce
    @mundo.update!(minuto_na_epoca: vinte_e_duas + 1440, epoca_em: inicio)
    tique(10)
    expect(@mapa.recursos['onda']).to be_nil
  end

  it 'a derrota no prazo quebra 1 trecho, derruba o morador da casa mais perto e a onda volta na noite seguinte' do
    fecha_a_palicada!
    tique(0)
    antes = @mapa.mapa_blocos.flat_map(&:objetos).count { |o| o['peca'] == 'trecho_de_palicada' }
    # 6 h de jogo = 540 s reais (fator 40): passou das 4h
    tique(560)
    depois = @mapa.mapa_blocos.flat_map(&:objetos).count { |o| o['peca'] == 'trecho_de_palicada' }
    expect(depois).to eq(antes - 1)
    expect(lobos.select { |l| l['estado'] == 'vivo' }).to be_empty
    expect(@mapa.recursos['onda']).to be_nil
    expect(vila['ultima_perdida_em']).to be_a(Integer)
    expect(vila['ultima_derrota']).to include('motivo' => 'prazo', 'carne' => 'sem_deposito')
    caidos = vila['moradores'].select { |m| m['estado'] == 'caido' }
    expect(caidos.size).to eq(1)
    expect(described_class.para_api(@mapa)).to include(estado: 'perdida')

    # a mesma noite não repete; a seguinte volta, mesmo com a paliçada quebrada
    tique(570)
    expect(@mapa.recursos['onda']).to be_nil
    @mundo.update!(epoca_em: inicio + 560.seconds, minuto_na_epoca: vinte_e_duas + 1440)
    tique(560 + 5)
    expect(@mapa.recursos['onda']).to be_present
    expect(described_class.para_api(@mapa)[:estado]).to eq('em_curso')
  end
end
