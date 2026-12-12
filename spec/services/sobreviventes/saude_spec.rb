# frozen_string_literal: true

require 'rails_helper'

# A saúde e a morte (L1.14; `sobrevivencia.md` §4.7 e §4.8; o PHB cap. 9). As regras puras passam pelos casos do
# `config/mundo/saude_casos.json` (os mesmos do front); o resto grava no sobrevivente e na agenda. O critério do roadmap:
# cair a 0 → os testes → morrer → voltar com +1 de exaustão; o corpo pode ser recolhido.
RSpec.describe Sobreviventes::Saude do
  include ActiveSupport::Testing::TimeHelpers

  casos = JSON.parse(Rails.root.join('config/mundo/saude_casos.json').read)
  so_simbolos = ->(h) { h.transform_keys(&:to_sym) }

  # o meio-dia do dia 1, no fator 40: 1 min de jogo = 1,5 s real
  let(:inicio) { Time.utc(2026, 10, 9, 12) }
  let(:group)  { create(:group) }
  let(:mundo)  { create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40) }
  let(:vila)   { create(:vila, group: group) }
  let(:ana)    { create(:sobrevivente, vila: vila, nome: 'Ana') }
  let(:bruno)  { create(:sobrevivente, vila: vila, nome: 'Bruno', pericias: %w[medicine survival]) }
  let(:graveto) { Item.create!(api_index: 'graveto-saude', name: 'Graveto', kind: 'material', weight_kg: BigDecimal('0.25')) }
  let(:pedra)   { Item.create!(api_index: 'pedra-saude', name: 'Pedra', kind: 'material') }

  # Os d20/d8/d4 da fonte `hmac` saem desta fila, na ordem; vazia, a fonte rola de verdade.
  let(:fila) { [] }
  before do
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original do |original, lados|
      fila.empty? ? original.call(lados) : fila.shift
    end
  end

  # o instante real do minuto de jogo (minutos pares a partir de 720: 3 s a cada 2 min)
  def momento_do(minuto)
    inicio + (((minuto - 720) * 3) / 2).seconds
  end

  def avanca_ate(minuto)
    travel_to(momento_do(minuto)) { Mundo::Avanca.call(mundo, agora: Time.current) }
  end

  describe 'as regras puras (os casos do front)' do
    casos['contra_a_morte'].each do |c|
      it("o teste contra a morte: #{c['nome']}") do
        expect(described_class.teste_contra_a_morte(**so_simbolos.call(c['entrada']))).to eq(c['esperado'])
      end
    end

    casos['dano'].each do |c|
      it("o dano: #{c['nome']}") { expect(described_class.dano(**so_simbolos.call(c['entrada']))).to eq(c['esperado']) }
    end

    casos['cura'].each do |c|
      it("a cura: #{c['nome']}") { expect(described_class.cura(**so_simbolos.call(c['entrada']))).to eq(c['esperado']) }
    end

    casos['volta'].each do |c|
      it("a volta: #{c['nome']}") { expect(described_class.volta(**so_simbolos.call(c['entrada']))).to eq(c['esperado']) }
    end

    casos['descanso_curto'].each do |c|
      it("o descanso curto: #{c['nome']}") do
        expect(described_class.descanso_curto(**so_simbolos.call(c['entrada']))).to eq(c['esperado'])
      end
    end

    casos['cadencia'].each do |c|
      it("a cadência: #{c['nome']}") do
        expect(described_class.minutos_de_jogo(c['entrada']['segundos_reais'], c['entrada']['fator'])).to eq(c['minutos'])
      end
    end

    casos['online'].each do |c|
      it("os minutos online: #{c['nome']}") do
        e = c['entrada']
        anterior = e['anterior'] && Mundo::Relogio.ms(Time.iso8601(e['anterior']))
        minutos = described_class.minutos_online(anterior, Mundo::Relogio.ms(Time.iso8601(e['agora'])),
                                                 janela_s: e['janela_s'])
        expect(minutos).to eq(c['minutos'])
      end
    end

    casos['medicina'].each do |c|
      it("a Medicina: #{c['nome']}") do
        expect(described_class.total_da_medicina(**so_simbolos.call(c['entrada']))).to eq(c['esperado'])
      end
    end
  end

  describe 'o contrato com o L1.11 (a virada do dia)' do
    it 'as assinaturas não mudaram' do
      expect(described_class.method(:recupera_no_descanso_longo).parameters).to eq([[:req, :sobrevivente], [:key, :nivel]])
      expect(described_class.method(:morre!).parameters).to eq([[:req, :sobrevivente], [:keyreq, :minuto]])
    end

    it 'o descanso longo devolve os PV cheios e os dados de vida, sem gravar' do
      ana.update!(pv: 3, dados_de_vida: 0)
      expect(described_class.recupera_no_descanso_longo(ana)).to eq('pv' => 8, 'dados_de_vida' => 1)
      expect(described_class.recupera_no_descanso_longo(ana, nivel: 4)).to eq('pv' => 8, 'dados_de_vida' => 2)
      expect(ana.reload.pv).to eq(3)
    end

    it 'o morre! grava a morte e mais nada: não marca a volta nem mexe nas necessidades' do
      ana.update!(pv: 0, caido_em: 800, sucessos_contra_a_morte: 1, falhas_contra_a_morte: 2, exaustao: 3)
      antes = ana.attributes.except('morto_em', 'caido_em', 'estabilizado_em', 'pv', 'sucessos_contra_a_morte',
                                    'falhas_contra_a_morte', 'updated_at')
      expect(described_class.morre!(ana, minuto: 810)).to eq(ana)
      ana.reload
      expect(ana).to have_attributes(morto_em: 810, caido_em: nil, estabilizado_em: nil, pv: 0,
                                     sucessos_contra_a_morte: 0, falhas_contra_a_morte: 0)
      expect(ana.attributes.slice(*antes.keys)).to eq(antes)
      expect(Mundo::Evento.count).to eq(0)
      expect(described_class.estado(ana)).to eq('morto')
    end
  end

  describe 'cair, testar, estabilizar' do
    it 'o dano que zera derruba: caído, os contadores do zero e o 1º teste um turno (4 min) depois' do
      conta = described_class.sofre_dano!(ana, dano: 9, minuto: 800, mundo: mundo)
      expect(conta['desfecho']).to eq('cai')
      expect(ana.reload).to have_attributes(pv: 0, caido_em: 800, estabilizado_em: nil)
      evento = mundo.eventos.to_a.then { |l| expect(l.size).to eq(1); l.first }
      expect(evento).to have_attributes(tipo: 'contra_a_morte', minuto: 804, chave: "contra_a_morte:#{ana.id}:800:804")
      expect(evento.dados).to eq('sobrevivente_id' => ana.id, 'caido_em' => 800, 'a_cada' => 4)
      expect(described_class.estado(ana)).to eq('caido')
    end

    it 'a sobra do tamanho do PV máximo mata na hora e marca a volta' do
      described_class.sofre_dano!(ana, dano: 16, minuto: 800, mundo: mundo)
      expect(described_class.estado(ana.reload)).to eq('morto')
      expect(mundo.eventos.to_a.then { |l| expect(l.size).to eq(1); l.first }).to have_attributes(tipo: 'retorno', minuto: 820, chave: "retorno:#{ana.id}:800")
    end

    it 'três sucessos estabilizam; o estabilizado acorda com 1 PV em 1d4 h de jogo' do
      described_class.sofre_dano!(ana, dano: 8, minuto: 800, mundo: mundo)
      fila.push(10, 15, 19, 2) # três sucessos; o 1d4 dá 2 h
      avanca_ate(812)
      expect(ana.reload).to have_attributes(estabilizado_em: 812, sucessos_contra_a_morte: 0, falhas_contra_a_morte: 0)
      desperta = mundo.eventos.pendentes.to_a.then { |l| expect(l.size).to eq(1); l.first }
      expect(desperta).to have_attributes(minuto: 932, chave: "contra_a_morte:#{ana.id}:800:desperta:812")
      expect(desperta.dados).to include('fase' => 'desperta', 'horas' => 2)

      avanca_ate(932)
      expect(ana.reload).to have_attributes(pv: 1, caido_em: nil, estabilizado_em: nil)
      expect(described_class.estado(ana)).to eq('vivo')
    end

    it 'o 20 natural acorda com 1 PV' do
      described_class.sofre_dano!(ana, dano: 8, minuto: 800, mundo: mundo)
      fila.push(20)
      avanca_ate(804)
      expect(ana.reload).to have_attributes(pv: 1, caido_em: nil)
      expect(mundo.eventos.pendentes).to be_empty
    end

    it 'a exaustão tira 2 por nível do teste (RC-15)' do
      ana.update!(exaustao: 2)
      described_class.sofre_dano!(ana, dano: 8, minuto: 800, mundo: mundo)
      fila.push(13)
      avanca_ate(804)
      expect(ana.reload.falhas_contra_a_morte).to eq(1)
      expect(mundo.eventos.find_by(minuto: 804).resultado).to include('natural' => 13, 'total' => 9, 'sucesso' => false)
    end

    it 'a Medicina de outro da vila estabiliza (SAB +1, proficiente +2, contra a CD 10)' do
      described_class.sofre_dano!(ana, dano: 8, minuto: 800, mundo: mundo)
      fila.push(7, 3) # 7 + 1 + 2 = 10; o 1d4 dá 3 h
      rolagem, estabilizou = described_class.estabiliza_o_outro!(ana, ajudante: bruno, minuto: 802, mundo: mundo)
      expect(estabilizou).to be(true)
      expect(rolagem.detalhe).to include('natural' => 7, 'sucesso' => true, 'cd' => 10)
      expect(described_class.estado(ana.reload)).to eq('estabilizado')
      # o teste do minuto 804 já estava marcado: estabilizado, ele não rola
      avanca_ate(804)
      expect(mundo.eventos.find_by(minuto: 804).resultado).to include('ignorado' => true)
      expect(mundo.eventos.pendentes.to_a.then { |l| expect(l.size).to eq(1); l.first }.minuto).to eq(802 + 180)
    end

    it 'a Medicina que falha não estabiliza; o mesmo ajudante no mesmo turno recebe a mesma rolagem' do
      described_class.sofre_dano!(ana, dano: 8, minuto: 800, mundo: mundo)
      fila.push(2)
      primeira, ok = described_class.estabiliza_o_outro!(ana, ajudante: bruno, minuto: 801, mundo: mundo)
      expect(ok).to be(false)
      segunda, = described_class.estabiliza_o_outro!(ana, ajudante: bruno, minuto: 803, mundo: mundo)
      expect(segunda.id).to eq(primeira.id)
      fila.push(15, 1)
      _, ok = described_class.estabiliza_o_outro!(ana, ajudante: bruno, minuto: 804, mundo: mundo)
      expect(ok).to be(true)
    end

    it 'recusa estabilizar a si mesmo, o de outra vila, quem não caiu e com o ajudante caído' do
      described_class.sofre_dano!(ana, dano: 8, minuto: 800, mundo: mundo)
      estranho = create(:sobrevivente)
      expect { described_class.estabiliza_o_outro!(ana, ajudante: ana, minuto: 801, mundo: mundo) }
        .to raise_error(described_class::Recusa, /a si mesmo/)
      expect { described_class.estabiliza_o_outro!(ana, ajudante: estranho, minuto: 801, mundo: mundo) }
        .to raise_error(described_class::Recusa, /outra vila/)
      expect { described_class.estabiliza_o_outro!(bruno, ajudante: ana, minuto: 801, mundo: mundo) }
        .to raise_error(described_class::Recusa, /de pé/)
      carla = create(:sobrevivente, vila: vila, nome: 'Carla')
      expect { described_class.estabiliza_o_outro!(bruno, ajudante: carla, minuto: 801, mundo: mundo) }
        .to raise_error(described_class::Recusa, /não está caído/)
    end

    it 'o dano no estabilizado tira a estabilidade, soma uma falha e recomeça os testes (sem corrente em dobro)' do
      described_class.sofre_dano!(ana, dano: 8, minuto: 800, mundo: mundo)
      fila.push(18, 4)
      described_class.estabiliza_o_outro!(ana, ajudante: bruno, minuto: 802, mundo: mundo)
      # o teste do 804 ainda está pendente: o dano não marca outro
      conta = described_class.sofre_dano!(ana, dano: 1, minuto: 803, mundo: mundo)
      expect(conta).to include('desfecho' => 'piora', 'falhas' => 1)
      expect(ana.reload).to have_attributes(estabilizado_em: nil, falhas_contra_a_morte: 1)
      testes = mundo.eventos.pendentes.where(tipo: 'contra_a_morte').reject { |e| e.dados['fase'] == 'desperta' }
      expect(testes.map(&:minuto)).to eq([804])

      # depois que ele foi ignorado (estabilizado), o dano marca a corrente nova
      ana2 = create(:sobrevivente, vila: vila, nome: 'Dora')
      described_class.sofre_dano!(ana2, dano: 8, minuto: 800, mundo: mundo)
      fila.push(18, 4)
      described_class.estabiliza_o_outro!(ana2, ajudante: bruno, minuto: 802, mundo: mundo)
      avanca_ate(804)
      described_class.sofre_dano!(ana2.reload, dano: 1, minuto: 806, mundo: mundo)
      expect(mundo.eventos.pendentes.where(tipo: 'contra_a_morte').where('chave LIKE ?', "contra_a_morte:#{ana2.id}:800:810"))
        .to exist
    end

    it 'a cura acorda o caído e os testes marcados não rolam' do
      described_class.sofre_dano!(ana, dano: 8, minuto: 800, mundo: mundo)
      expect(described_class.cura!(ana, cura: 3)).to eq('pv' => 3, 'acorda' => true)
      expect(ana.reload).to have_attributes(pv: 3, caido_em: nil)
      avanca_ate(804)
      expect(mundo.eventos.find_by(minuto: 804).resultado).to include('ignorado' => true)
      expect(Dados::Rolagem.count).to eq(0)
    end
  end

  describe 'o critério do roadmap: cai → testes → morre → volta com +1 de exaustão; o corpo se recolhe' do
    it 'de ponta a ponta, pela agenda' do
      ana.update!(exaustao: 1)
      ana.itens.create!(item: graveto, quantidade: 3)
      described_class.sofre_dano!(ana, dano: 8, minuto: 800, mundo: mundo)

      fila.push(5, 14, 3, 2) # −2 da exaustão: 3 falha, 12 passa, 1 falha, 0 falha
      avanca_ate(816)
      ana.reload
      expect(described_class.estado(ana)).to eq('morto')
      expect(ana).to have_attributes(morto_em: 816, pv: 0, exaustao: 1, corpo_min_online: 0)
      resultados = mundo.eventos.where(tipo: 'contra_a_morte').order(:minuto).map { |e| e.resultado['desfecho'] }
      expect(resultados).to eq(%w[segue segue segue morre])
      volta = mundo.eventos.pendentes.to_a.then { |l| expect(l.size).to eq(1); l.first }
      expect(volta).to have_attributes(tipo: 'retorno', minuto: 836)
      expect(volta.dados).to eq('sobrevivente_id' => ana.id, 'morto_em' => 816, 'exaustao' => 1)

      avanca_ate(836)
      ana.reload
      expect(ana).to have_attributes(pv: 8, exaustao: 2, morto_em: 816, caido_em: nil)
      expect(described_class.estado(ana)).to eq('vivo')
      expect(described_class.corpo?(ana)).to be(true)

      itens = described_class.recolhe_o_corpo!(ana, por: bruno)
      expect(itens.map { |i| [i[:nome], i[:quantidade]] }).to eq([['Graveto', 3]])
      expect(bruno.itens.to_a.then { |l| expect(l.size).to eq(1); l.first }).to have_attributes(item_id: graveto.id, quantidade: 3)
      expect(ana.reload).to have_attributes(morto_em: nil, corpo_min_online: 0)
      expect(ana.itens).to be_empty
    end

    it 'quem morre de exaustão 6 volta com 5' do
      ana.update!(exaustao: 6)
      described_class.morre_e_marca_a_volta!(ana, minuto: 800, mundo: mundo)
      avanca_ate(820)
      expect(ana.reload).to have_attributes(exaustao: 5, pv: 8, morto_em: nil)
    end

    it 'a volta não toca a fome, a sede nem o sono' do
      ana.update!(comida_g_hoje: 123)
      antes = ana.reload.attributes.slice('comida_g_hoje', 'deitado_em', 'molhado_ate')
      described_class.morre_e_marca_a_volta!(ana, minuto: 800, mundo: mundo)
      avanca_ate(820)
      expect(ana.reload.attributes.slice(*antes.keys)).to eq(antes)
    end

    it 'quem só passou pelo morre! ganha a volta pela rede (marca_a_volta!), sem duplicar' do
      described_class.morre!(ana, minuto: 800)
      2.times { described_class.marca_a_volta!(ana, mundo: mundo) }
      expect(mundo.eventos.where(tipo: 'retorno').count).to eq(1)
      expect(described_class.marca_a_volta!(bruno, mundo: mundo)).to be_nil
    end
  end

  describe 'o corpo' do
    before do
      ana.itens.create!(item: graveto, quantidade: 2)
      described_class.morre_e_marca_a_volta!(ana, minuto: 800, mundo: mundo)
    end

    it 'o relógio do corpo só anda com o dono online, e some com os itens nos 30 min' do
      t = inicio
      # um batimento por minuto: 29 minutos online
      29.times { |i| described_class.conta_o_corpo!(ana, anterior: t + (i * 60), agora: t + ((i + 1) * 60)) }
      expect(ana.reload.corpo_min_online).to eq(29)
      # o buraco de 2 h (offline) não conta
      expect(described_class.conta_o_corpo!(ana, anterior: t + (29 * 60), agora: t + 7200)).to include('sumiu' => false)
      expect(ana.reload.corpo_min_online).to eq(29)
      # o primeiro batimento depois de abrir (sem anterior) não conta
      described_class.conta_o_corpo!(ana, anterior: nil, agora: t + 7300)
      expect(ana.reload.corpo_min_online).to eq(29)

      fim = described_class.conta_o_corpo!(ana, anterior: t + 7300, agora: t + 7370)
      expect(fim).to eq('corpo' => false, 'corpo_min_online' => 30, 'sumiu' => true)
      ana.reload
      expect(ana.itens).to be_empty
      expect(ana).to have_attributes(corpo_min_online: 0, morto_em: 800) # ainda morta: o morto_em espera a volta
      expect { described_class.recolhe_o_corpo!(ana, por: bruno) }.to raise_error(described_class::Recusa, /não há corpo/)
    end

    it 'o dono que voltou recolhe o próprio corpo: os itens ficam com ele' do
      avanca_ate(820)
      itens = described_class.recolhe_o_corpo!(ana.reload, por: ana)
      expect(itens.size).to eq(1)
      expect(ana.reload).to have_attributes(morto_em: nil)
      expect(ana.itens.to_a.then { |l| expect(l.size).to eq(1); l.first }.quantidade).to eq(2)
    end

    it 'o outro recolhe antes da volta: a volta acha o corpo vazio e limpa a âncora' do
      itens = described_class.recolhe_o_corpo!(ana, por: bruno)
      expect(itens.size).to eq(1)
      expect(ana.reload.morto_em).to eq(800)
      avanca_ate(820)
      expect(ana.reload).to have_attributes(pv: 8, morto_em: nil)
    end

    it 'as recusas: de outra vila, caído, com o próprio corpo por recolher, e o corpo que passou do tempo' do
      estranho = create(:sobrevivente)
      expect { described_class.recolhe_o_corpo!(ana, por: estranho) }.to raise_error(described_class::Recusa, /outra vila/)
      bruno.itens.create!(item: pedra, quantidade: 1)
      described_class.morre_e_marca_a_volta!(bruno, minuto: 801, mundo: mundo)
      expect { described_class.recolhe_o_corpo!(ana, por: bruno) }.to raise_error(described_class::Recusa, /de pé/)
      avanca_ate(822)
      expect { described_class.recolhe_o_corpo!(ana, por: bruno.reload) }
        .to raise_error(described_class::Recusa, /próprio corpo/)

      ana.reload.update!(corpo_min_online: 30)
      expect { described_class.recolhe_o_corpo!(ana, por: bruno) }.to raise_error(described_class::Recusa, /já se foi/)
      expect(ana.reload.itens).to be_empty
    end

    it 'morrer de novo antes de recolher junta os corpos e zera o relógio' do
      avanca_ate(820)
      ana.reload.update!(corpo_min_online: 12)
      ana.itens.create!(item: pedra, quantidade: 1)
      described_class.morre_e_marca_a_volta!(ana, minuto: 900, mundo: mundo)
      expect(ana.reload).to have_attributes(morto_em: 900, corpo_min_online: 0)
      expect(described_class.corpo_para_api(ana)[:itens].map { |i| i[:nome] }).to eq(%w[Graveto Pedra])
    end
  end

  describe 'o descanso curto' do
    it 'gasta os dados de vida, 1d8 + CON cada, até o PV cheio' do
      ana.update!(pv: 1, dados_de_vida: 1, atributos: ana.atributos.merge('con' => 14, 'dex' => 10))
      fila.push(5)
      conta, rolagens = described_class.descansa_curto!(ana, dados: 3, minuto: 800)
      expect(conta).to eq('pv' => 8, 'dados_de_vida' => 0, 'curas' => [7])
      expect(rolagens.to_a.then { |l| expect(l.size).to eq(1); l.first }).to have_attributes(expressao: '1d8+2', total: 7, fonte: 'hmac')
      expect(ana.reload).to have_attributes(pv: 8, dados_de_vida: 0)
    end

    it 'repetir o pedido no mesmo minuto devolve as mesmas rolagens' do
      ana.update!(pv: 1, dados_de_vida: 1)
      fila.push(3)
      _, primeira = described_class.descansa_curto!(ana, dados: 1, minuto: 800)
      ana.update!(pv: 1, dados_de_vida: 1)
      _, segunda = described_class.descansa_curto!(ana, dados: 1, minuto: 800)
      expect(segunda.map(&:id)).to eq(primeira.map(&:id))
    end

    it 'o Bruxo com o pacto gasto descansa curto com o PV cheio (0 dado) e o pacto volta' do
      ana.update!(tutorial: { 'magias' => { 'gastos' => { 'pact' => 1, '1' => 1 } } })
      conta, rolagens = described_class.descansa_curto!(ana, dados: 0, minuto: 800)
      expect(rolagens.to_a).to be_empty
      expect(conta['pv']).to eq(ana.pv_max)
      expect(ana.reload.tutorial.dig('magias', 'gastos')).to eq('1' => 1)
    end

    it 'recusa sem dado de vida, com o PV cheio e caído' do
      expect { described_class.descansa_curto!(ana, dados: 1, minuto: 800) }.to raise_error(described_class::Recusa, /cheios/)
      ana.update!(pv: 3, dados_de_vida: 0)
      expect { described_class.descansa_curto!(ana, dados: 1, minuto: 800) }.to raise_error(described_class::Recusa, /dado de vida/)
      described_class.sofre_dano!(ana, dano: 3, minuto: 800, mundo: mundo)
      expect { described_class.descansa_curto!(ana, dados: 1, minuto: 800) }.to raise_error(described_class::Recusa, /de pé/)
    end
  end
end
