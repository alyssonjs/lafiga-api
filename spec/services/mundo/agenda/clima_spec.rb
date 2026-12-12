# frozen_string_literal: true

require 'rails_helper'

# O clima pela semente na agenda (L1.9): a vila com semente tem os episódios do dia marcados como eventos `clima`, um
# por episódio, idempotentes pela chave; a virada (4h) marca o dia seguinte. Os dados são os da fonte `hmac` de verdade
# (sem fila): o que se confere é a forma, a repetição e o que a regra garante (a primeira noite sempre chove).
RSpec.describe Mundo::Agenda::Clima do
  include ActiveSupport::Testing::TimeHelpers

  # o 1º dia do outono (o dia 240), às 2h, no fator 40: o dia do clima é o 239 (das 4h do dia 239 às 4h do 240)
  let(:m0)     { 345_720 }
  let(:inicio) { Time.utc(2026, 10, 9, 12) }
  let(:group)  { create(:group) }
  let!(:mundo) { create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: m0, fator: 40) }
  let(:vila)   { create(:vila, group: group, semente: 11) }
  let(:noite)  { (240 * 1440) + 1140 } # as 19h do dia 240

  def real(minuto)
    inicio + (((minuto - m0) * 3) + 1).div(2).seconds
  end

  def corre!(minuto)
    r = travel_to(real(minuto)) { Mundo::Avanca.call(mundo, agora: Time.current) }
    expect(r.erro).to be_nil
    vila.reload
    r
  end

  def do_clima(dia)
    mundo.eventos.where(tipo: 'clima').where('chave LIKE ?', "%:semente-dia-#{dia}").order(:minuto)
  end

  it 'sem semente, nada se marca (só o clima de dev e o dos testes)' do
    sem = create(:vila, group: create(:group))
    expect(described_class.garante!(mundo, sem, m0)).to be_nil
    expect(mundo.eventos.where(tipo: 'clima')).to be_empty
    expect(sem.reload.dia_da_chegada).to be_nil
  end

  it 'marca hoje (o que ainda não acabou) e amanhã, uma vez só; a primeira noite é a de amanhã às 19h–21h' do
    hoje, amanha = described_class.garante!(mundo, vila, m0)
    expect(vila.reload.dia_da_chegada).to eq(240)
    expect([hoje['dia'], amanha['dia']]).to eq([239, 240])
    expect(amanha['primeira_noite']).to be(true)
    expect(amanha['episodios'].size).to eq(1)
    expect(amanha['episodios'].first).to include('chuva' => 'fraca', 'vento_forte' => false)
    expect(amanha['episodios'].first['inicio']).to be_between(noite, noite + 120)

    marcados = do_clima(240).to_a
    expect(marcados.map(&:minuto)).to eq([amanha['episodios'].first['inicio']])
    expect(marcados.first.dados).to include('vila_id' => vila.id, 'chuva' => 'fraca', 'vento_forte' => false,
                                            'duracao_min' => amanha['episodios'].first['duracao_min'])
    expect(do_clima(239).map(&:minuto)).to eq(hoje['episodios'].reject { |e| e['fim'] <= m0 }.map { |e| e['inicio'] })

    antes = mundo.eventos.count
    described_class.garante!(mundo, vila, m0 + 30)
    expect(mundo.eventos.count).to eq(antes)
    expect(vila.reload.dia_da_chegada).to eq(240)
  end

  it 'mesma semente, mesmo clima (em outra vila, em outro grupo); outra semente, outro' do
    outro = create(:group)
    outro_mundo = create(:mundo, group: outro, epoca_em: inicio, minuto_na_epoca: m0, fator: 40)
    gemea = create(:vila, group: outro, semente: 11)
    outra = create(:vila, group: create(:group), semente: 12)
    dias = (241..260).to_a

    a = dias.map { |d| described_class.do_dia(mundo, vila, d) }
    b = dias.map { |d| described_class.do_dia(outro_mundo, gemea, d) }
    c = dias.map { |d| described_class.do_dia(mundo, outra, d) }
    expect(b).to eq(a)
    expect(c.map { |d| d['episodios'] }).not_to eq(a.map { |d| d['episodios'] })
    expect(described_class.dados_do_dia(11, 241)).to eq(described_class.dados_do_dia(11, 241))
    expect(Dados::Rolagem.where(chave: described_class.chave_dos_dados(11, 241)).count).to eq(1)
    # a cada vez que se pede, a mesma resposta (a rolagem selada)
    expect(dias.map { |d| described_class.do_dia(mundo, vila, d) }).to eq(a)
  end

  it 'a virada das 4h marca o dia seguinte e o põe no resultado' do
    described_class.garante!(mundo, vila, m0)
    Mundo::Agenda::ViradaDoDia.marca_a_proxima(mundo, vila, m0)
    expect(do_clima(241)).to be_empty

    corre!(m0 + 120) # as 4h do dia 240
    virada = mundo.eventos.find_by!(tipo: 'virada_do_dia', minuto: m0 + 120)
    expect(virada.resultado['clima'].map { |d| d['dia'] }).to eq([240, 241])
    amanha = described_class.do_dia(mundo, vila, 241)
    expect(do_clima(241).map(&:minuto)).to eq(amanha['episodios'].map { |e| e['inicio'] })
    expect(virada.resultado['clima'].last['episodios']).to eq(amanha['episodios'])
  end

  it 'o tempo anda e chove: a primeira noite molha a vila e para no fim' do
    _, amanha = described_class.garante!(mundo, vila, m0)
    ep = amanha['episodios'].first
    corre!(ep['inicio'] + 1)
    expect(vila.clima).to include('chuva' => 'fraca', 'vento_forte' => false, 'desde' => ep['inicio'], 'ate' => ep['fim'])
    expect(Sobreviventes::Termica.chuva(vila.clima, ep['inicio'] + 1)).to eq('fraca')

    corre!(ep['fim'])
    expect(vila.clima).to include('chuva' => 'nenhuma', 'desde' => ep['fim'])
  end

  it 'a rota de dev vale por cima: o fim do episódio da semente não apaga o clima que o dev pôs depois' do
    _, amanha = described_class.garante!(mundo, vila, m0)
    ep = amanha['episodios'].first
    corre!(ep['inicio'] + 1)
    described_class.marca(mundo, vila, minuto: ep['inicio'] + 2, chuva: 'forte', duracao_min: nil, origem: 'dev')
    corre!(ep['fim'] + 1)
    expect(vila.clima).to include('chuva' => 'forte', 'desde' => ep['inicio'] + 2)
    fim = mundo.eventos.find_by!(tipo: 'clima', minuto: ep['fim'])
    expect(fim.resultado).to include('ignorado' => 'outro clima')
  end

  it 'a previsão: o de agora, as tarefas, o próximo e os dois dias' do
    described_class.garante!(mundo, vila, m0)
    p = described_class.previsao(mundo, vila.reload, m0)
    expect(p).to include('minuto' => m0, 'semente' => 11, 'versao' => 1, 'dia' => 239, 'dia_da_chegada' => 240)
    expect(p['dias'].map { |d| d['dia'] }).to eq([239, 240])
    expect(p['atual']).to include('chuva' => 'nenhuma', 'vento_forte' => false, 'tipo' => 'firme')
    expect(p['tarefas']).to include('tipo' => 'firme', 'severo' => false)
    expect(p['proximo']).to eq(Mundo::Clima.proximo(p['dias'].flat_map { |d| d['episodios'] }, m0))
    expect(p['proximo']).to be_present # a primeira noite, pelo menos
  end

  # A revisão do L1.9 (achados 1, 2 e 6)
  it 'REGRESSAO: duas chamadas ao mesmo tempo (a vila de cada uma lida antes de a outra gravar) gravam a chegada uma vez só' do
    # as 18h59 e as 19h do dia 240: sozinhas, dariam a primeira noite no 240 e no 241
    antes = (240 * 1440) + 1139
    expect([Mundo::Clima.dia_da_chegada(antes), Mundo::Clima.dia_da_chegada(antes + 1)]).to eq([240, 241])
    a = Vila.find(vila.id)
    b = Vila.find(vila.id) # ainda sem o dia
    described_class.garante!(mundo, a, antes)
    described_class.garante!(mundo, b, antes + 1)
    expect(vila.reload.dia_da_chegada).to eq(240)
    expect(b.dia_da_chegada).to eq(240)
  end

  it 'REGRESSAO: no início do mundo, a chuva de ontem que entra pela noite marca a partir do minuto 0, com o mesmo fim' do
    allow(described_class).to receive(:dados_do_dia).and_return([1, 100, 80, 100, 100, 100, 1, 1, 1, 1])
    ontem = described_class.do_dia(mundo, vila, -1)['episodios']
    expect(ontem.map { |e| e.slice('inicio', 'fim') }).to eq([{ 'inicio' => -75, 'fim' => 240 }])

    expect { described_class.garante!(mundo, vila, 0) }.not_to raise_error
    marcados = do_clima(-1).to_a
    expect(marcados.map(&:minuto)).to eq([0])
    expect(marcados.first.dados).to include('chuva' => 'fraca', 'duracao_min' => 240)
    expect(described_class.previsao(mundo, vila.reload, 0)['dia']).to eq(-1)
  end

  it 'REGRESSAO: o dev troca o clima no minuto em que começa um episódio: o fim do episódio não apaga o do dev' do
    x = m0 + 10
    described_class.marca(mundo, vila, minuto: x, chuva: 'fraca', duracao_min: 60, origem: "#{described_class::ORIGEM}-dia-239")
    described_class.marca(mundo, vila, minuto: x, chuva: 'forte', duracao_min: nil, origem: 'dev')
    corre!(x)
    expect(vila.clima).to include('chuva' => 'forte', 'desde' => x)

    corre!(x + 60)
    expect(vila.clima).to include('chuva' => 'forte', 'desde' => x)
    expect(mundo.eventos.find_by!(tipo: 'clima', minuto: x + 60).resultado).to include('ignorado' => 'outro clima')
  end
end
