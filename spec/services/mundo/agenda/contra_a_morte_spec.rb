# frozen_string_literal: true

require 'rails_helper'

# O teste contra a morte na agenda (L1.14; plano D11): o d20 da fonte `hmac` pela chave do evento; reprocessar o mesmo
# evento devolve o MESMO resultado e não grava nada de novo (nem rolagem, nem evento, nem o sobrevivente).
RSpec.describe Mundo::Agenda::ContraAMorte do
  let(:group) { create(:group) }
  let(:mundo) { create(:mundo, group: group, epoca_em: Time.utc(2026, 10, 9, 12), minuto_na_epoca: 720, fator: 40) }
  let(:vila)  { create(:vila, group: group) }
  let(:ana)   { create(:sobrevivente, vila: vila) }

  let(:fila) { [] }
  before do
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original do |original, lados|
      fila.empty? ? original.call(lados) : fila.shift
    end
  end

  def caida!
    Sobreviventes::Saude.sofre_dano!(ana, dano: 8, minuto: 800, mundo: mundo)
    mundo.eventos.find_by!(minuto: 804)
  end

  def retrato
    [ana.reload.attributes.except('updated_at'), Dados::Rolagem.count, mundo.eventos.order(:id).pluck(:chave, :minuto)]
  end

  def processa_duas_vezes(evento)
    primeiro = described_class.call(evento, Mundo::Relogio.momento(evento.minuto))
    depois = retrato
    segundo = described_class.call(evento.reload, Mundo::Relogio.momento(evento.minuto))
    expect(segundo).to eq(primeiro)
    expect(retrato).to eq(depois)
    primeiro
  end

  it 'a falha soma, marca o próximo teste e reprocessar dá o mesmo' do
    fila.push(6)
    fim = processa_duas_vezes(caida!)
    expect(fim).to eq('sobrevivente_id' => ana.id, 'caido_em' => 800, 'natural' => 6, 'total' => 6, 'sucesso' => false,
                      'sucessos' => 0, 'falhas' => 1, 'desfecho' => 'segue')
    expect(ana.reload.falhas_contra_a_morte).to eq(1)
    expect(mundo.eventos.where(minuto: 808).pluck(:chave)).to eq(["contra_a_morte:#{ana.id}:800:808"])
    rolagem = Dados::Rolagem.find_by!(chave: "mundo:#{mundo.id}:agenda:contra_a_morte:#{ana.id}:800:804")
    expect(rolagem).to have_attributes(fonte: 'hmac', expressao: '1d20')
    expect(rolagem.contexto['antes']).to eq('sucessos' => 0, 'falhas' => 0, 'exaustao' => 0)
  end

  it 'a terceira falha mata e marca a volta; reprocessar não mata de novo nem marca outra' do
    evento = caida!
    ana.update!(falhas_contra_a_morte: 2)
    fila.push(4)
    fim = processa_duas_vezes(evento)
    expect(fim['desfecho']).to eq('morre')
    expect(Sobreviventes::Saude.morto?(ana.reload)).to be(true)
    expect(mundo.eventos.where(tipo: 'retorno').pluck(:minuto)).to eq([824])
  end

  it 'o terceiro sucesso estabiliza e marca o despertar; reprocessar dá o mesmo' do
    evento = caida!
    ana.update!(sucessos_contra_a_morte: 2)
    fila.push(11, 3)
    fim = processa_duas_vezes(evento)
    expect(fim['desfecho']).to eq('estabiliza')
    expect(ana.reload.estabilizado_em).to eq(804)
    desperta = mundo.eventos.find_by!(chave: "contra_a_morte:#{ana.id}:800:desperta:804")
    expect(desperta).to have_attributes(minuto: 984)
  end

  it 'o despertar dá 1 PV uma vez; reprocessar devolve o mesmo resultado sem gravar' do
    evento = caida!
    ana.update!(sucessos_contra_a_morte: 2)
    fila.push(11, 1)
    described_class.call(evento, Mundo::Relogio.momento(804))
    desperta = mundo.eventos.find_by!(chave: "contra_a_morte:#{ana.id}:800:desperta:804")
    fim = processa_duas_vezes(desperta)
    expect(fim).to eq('sobrevivente_id' => ana.id, 'caido_em' => 800, 'fase' => 'desperta', 'estabilizado_em' => 804,
                      'horas' => 1, 'pv' => 1)
    expect(ana.reload).to have_attributes(pv: 1, caido_em: nil)
  end

  it 'a queda que já acabou não rola: ignorado, e reprocessar dá o mesmo' do
    evento = caida!
    Sobreviventes::Saude.cura!(ana, cura: 2)
    fim = processa_duas_vezes(evento)
    expect(fim).to eq('sobrevivente_id' => ana.id, 'caido_em' => 800, 'ignorado' => true)
    expect(Dados::Rolagem.count).to eq(0)
  end

  it 'sem a fila, o natural é o da fonte hmac pela chave do evento (o mesmo em qualquer processo)' do
    evento = caida!
    natural = described_class.call(evento, Mundo::Relogio.momento(804))['natural']
    esperado = Dados::Fonte::Hmac.new("mundo:#{mundo.id}:agenda:#{evento.chave}").d(20)
    expect(natural).to eq(esperado)
  end
end
