# frozen_string_literal: true

require 'rails_helper'

# A prova da arma (R6, passo C03 do `o-caminho`): à tarde, um lobo solitário na trilha dos marcos para quem tem o passo aberto;
# vencer (o lobo cai ou foge) fecha; cair não fecha e o lobo volta no outro dia; a tarde que acaba dispersa o lobo.
RSpec.describe Sobreviventes::ProvaDaArma do
  let(:inicio) { Time.utc(2026, 10, 20, 12) }
  let(:tres_da_tarde) { 181 * 1440 + 15 * 60 }
  let(:vila_semeada) do
    { 'col' => 60, 'lin' => 60, 'casas' => [],
      'marcos' => [{ 'id' => 'marco-1', 'col' => 30, 'lin' => 60 }, { 'id' => 'marco-2', 'col' => 45, 'lin' => 60 },
                   { 'id' => 'marco-3', 'col' => 55, 'lin' => 60 }],
      'moradores' => [{ 'id' => 'tome', 'nome' => 'Tomé', 'oficio' => 'construtor', 'estado' => 'morando', 'casa' => 0 }] }
  end
  let(:feitos) { %w[P15-machado T06-noite D06-defesa C01-classe C02-arma] }

  before do
    dono = create(:user)
    @servidor, = Servidores::Cria.call(user: dono, semente: 7)
    Vilas::Entra.call(user: dono, servidor: @servidor)
    @mapa = @servidor.mapa_em_blocos
    @mundo = @servidor.mundo
    @mundo.update!(epoca_em: inicio, minuto_na_epoca: tres_da_tarde)
    @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => vila_semeada))
    @mapa.garante_blocos!(Servidores::Recursos.blocos_do_raio(@mapa, 45, 60, 24))
    @sobrevivente = create(:sobrevivente, vila: @servidor.vila, user: dono, pv: 40, pv_max: 40, classe: 'fighter',
                                          pericias_da_classe: %w[acrobatics history])
    @sobrevivente.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => 45, 'lin' => 60, 'dia_da_chegada' => 180 },
                          tutorial: { 'feitos' => feitos, 'trilha_abre_minuto' => 0, 'defesa_abre_minuto' => 0,
                                      'caminho_abre_minuto' => 0 })
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original { |_o, lados| lados == 20 ? 14 : 1 }
  end

  # o tique `segundos` reais depois do início, com o jogador online
  def tique(segundos)
    agora = inicio + segundos.seconds
    @sobrevivente.update!(batimento_em: agora)
    described_class.tique!(agora: agora)
    @mapa.reload
  end

  def lobo
    @mapa.mapa_blocos.flat_map(&:objetos).find { |o| o['tipo'] == 'bicho' && o['prova'] }
  end

  def prova
    @mapa.reload.recursos.dig('prova_da_arma', @sobrevivente.id.to_s)
  end

  def acaba_o_lobo!(mudanca)
    bloco = @mapa.mapa_blocos.find { |b| b.objetos.any? { |o| o['prova'] } }
    Sobreviventes::CacaNoMundo.grava!(bloco, Sobreviventes::CacaNoMundo.troca(bloco.objetos, lobo.merge(mudanca)), nil)
  end

  it 'solta UM lobo marcado, perto do 2º marco, para quem tem o passo aberto; a matilha da toca não o conta' do
    tique(0)
    expect(lobo).to include('especie' => 'lobo', 'prova' => true, 'prova_de' => @sobrevivente.id, 'estado' => 'vivo')
    expect(Sobreviventes::Caca.distancia(lobo['col'], lobo['lin'], 45, 60)).to be_between(4, 8)
    expect(prova).to include('estado' => 'solta', 'lobo' => lobo['id'])
    expect(Sobreviventes::Matilha.lobos_do_mapa(@mapa)).to be_empty
    tique(5)
    expect(@mapa.mapa_blocos.flat_map(&:objetos).count { |o| o['prova'] }).to eq(1)
    expect(described_class.para_api(@mapa, @sobrevivente)).to include(estado: 'solta')
  end

  it 'não solta sem o passo aberto: sem a arma feita, de noite, sem classe ou com a prova feita' do
    @sobrevivente.update!(tutorial: @sobrevivente.tutorial.merge('feitos' => feitos - ['C02-arma']))
    tique(0)
    expect(lobo).to be_nil

    @sobrevivente.update!(tutorial: @sobrevivente.tutorial.merge('feitos' => feitos + ['C03-prova']))
    tique(5)
    expect(lobo).to be_nil

    @sobrevivente.update!(tutorial: @sobrevivente.tutorial.merge('feitos' => feitos), classe: nil)
    tique(10)
    expect(lobo).to be_nil

    @sobrevivente.update!(classe: 'fighter')
    @mundo.update!(minuto_na_epoca: 181 * 1440 + 21 * 60)
    tique(15)
    expect(lobo).to be_nil
  end

  it 'o lobo que cai fecha a prova como vencida (a carcaça fica para esfolar)' do
    tique(0)
    acaba_o_lobo!('pv' => 0, 'estado' => 'abatido')
    tique(5)
    expect(prova).to include('estado' => 'vencida', 'como' => 'abatido')
    expect(lobo).to include('estado' => 'abatido')
    tique(10)
    expect(@mapa.mapa_blocos.flat_map(&:objetos).count { |o| o['prova'] }).to eq(1)
  end

  it 'o lobo a ≤ 25% dos PV foge: vencida, e ele some do mapa' do
    tique(0)
    acaba_o_lobo!('pv' => 2)
    tique(5)
    expect(prova).to include('estado' => 'vencida', 'como' => 'fugiu')
    expect(lobo).to be_nil
  end

  it 'cair para o lobo não fecha: perdida, o lobo some e volta na tarde seguinte' do
    tique(0)
    @sobrevivente.update!(pv: 0)
    tique(5)
    expect(prova).to include('estado' => 'perdida')
    expect(lobo).to be_nil
    # na mesma tarde não vem outro
    @sobrevivente.update!(pv: 40)
    tique(10)
    expect(lobo).to be_nil

    @mundo.update!(minuto_na_epoca: 182 * 1440 + 15 * 60)
    tique(15)
    expect(lobo).to include('prova' => true)
    expect(prova).to include('estado' => 'solta', 'dia' => 182)
  end

  it 'a tarde que acaba (18h) sem desfecho dispersa o lobo' do
    tique(0)
    @mundo.update!(minuto_na_epoca: 181 * 1440 + 18 * 60)
    tique(5)
    expect(prova).to include('estado' => 'dispersa')
    expect(lobo).to be_nil
  end

  it 'o lobo persegue e morde só o dono da prova, e fica parado longe dele' do
    tique(0)
    sol = lobo
    # o dono longe do faro (30 células): o lobo não anda
    @sobrevivente.update!(posicao: @sobrevivente.posicao.merge('col' => 45, 'lin' => 130))
    tique(5)
    expect(lobo).to include('col' => sol['col'], 'lin' => sol['lin'])
    # o dono perto: o lobo se aproxima
    @sobrevivente.update!(posicao: @sobrevivente.posicao.merge('col' => 45, 'lin' => 60))
    tique(10)
    expect(Sobreviventes::Caca.distancia(lobo['col'], lobo['lin'], 45, 60)).to be < Sobreviventes::Caca.distancia(sol['col'], sol['lin'], 45, 60)
  end
end
