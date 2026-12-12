# frozen_string_literal: true

require 'rails_helper'

# A virada do dia (L1.11; `sobrevivencia.md` §4.15 e §7) pela agenda: o relógio salta como o `dev/avancar`
# (`Mundo#avanca!`) e a agenda vencida corre como na leitura do mundo (`Mundo::Avanca` com a hora real). O critério do
# roadmap: dias sem comer → a exaustão; sair e voltar 24 h → nenhum nível novo.
RSpec.describe Mundo::Agenda::ViradaDoDia do
  include ActiveSupport::Testing::TimeHelpers

  # o meio-dia do dia 0, no fator 40
  let(:inicio) { Time.utc(2026, 10, 9, 12) }
  let(:group)  { create(:group) }
  let!(:mundo) { create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40) }
  let(:vila)   { create(:vila, group: group) }
  let!(:ana)   { create(:sobrevivente, vila: vila, nome: 'Ana') }

  # Os d20 da fonte `hmac` saem desta fila, na ordem; vazia, a fonte rola de verdade (a selada, a mesma a cada vez).
  let(:fila) { [] }
  before do
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original do |original, lados|
      fila.empty? ? original.call(lados) : fila.shift
    end
    described_class.marca_a_proxima(mundo, vila, 720)
  end

  # O dia de quem joga: bebe os 3 L, deita (o descanso fecha na virada e o sono não testa), o relógio salta 24 h e a
  # agenda corre com o batimento de agora (online). Devolve a exaustão depois da virada.
  def um_dia_online!(quem, real, agua_ml: 3000, comida_g: 0)
    travel_to(real) do
      minuto = mundo.reload.minuto_em(Time.current)
      quem.each do |s|
        s.reload.update!(agua_ml_hoje: agua_ml, comida_g_hoje: comida_g)
        Sobreviventes::Descanso.deita!(s, minuto: minuto)
      end
      mundo.avanca!(agora: Time.current, minutos: 1440)
      quem.each { |s| s.update!(batimento_em: Time.current) }
      Mundo::Avanca.call(mundo, agora: Time.current)
    end
  end

  def virada_do(dia)
    mundo.eventos.find_by!(chave: described_class.chave(vila.id, dia))
  end

  describe 'o critério do roadmap: dias sem comer' do
    it 'CON 10: três viradas sem comer chegam ao limite (6 meios-dias) sem cobrar; a quarta dá a exaustão 1' do
      exaustoes = (1..4).map do |dia|
        um_dia_online!([ana], inicio + (dia * 60).seconds)
        ana.reload.slice('meios_dias_sem_comer', 'exaustao')
      end

      expect(exaustoes).to eq([
        { 'meios_dias_sem_comer' => 2, 'exaustao' => 0 }, { 'meios_dias_sem_comer' => 4, 'exaustao' => 0 },
        { 'meios_dias_sem_comer' => 6, 'exaustao' => 0 }, { 'meios_dias_sem_comer' => 8, 'exaustao' => 1 },
      ])
      expect(virada_do(4).resultado.dig('sobreviventes', ana.id.to_s)).to include('cobra' => true, 'exaustao' => 1)
    end

    it 'CON 8 (o exemplo do §5): 2, 4, 6 → a exaustão 1 na terceira' do
      ana.update!(atributos: ana.atributos.merge('con' => 8, 'cha' => 10))
      3.times { |i| um_dia_online!([ana], inicio + ((i + 1) * 60).seconds) }
      expect(ana.reload).to have_attributes(meios_dias_sem_comer: 6, exaustao: 1)
    end

    it 'zera a comida e a água do dia e marca a próxima virada' do
      um_dia_online!([ana], inicio + 60.seconds, comida_g: 250)
      expect(ana.reload).to have_attributes(comida_g_hoje: 0, agua_ml_hoje: 0, meios_dias_sem_comer: 1)
      expect(virada_do(1)).to have_attributes(minuto: 1680, processado_em: be_present)
      expect(virada_do(2)).to have_attributes(minuto: 3120, processado_em: nil)
    end
  end

  describe 'o offline nunca cobra' do
    before { ana.update!(meios_dias_sem_comer: 6, batimento_em: inicio) }

    it 'sair e voltar 24 h depois (a leitura do mundo antes do batimento): nenhum nível novo; a fome para no limite' do
      travel_to(inicio + 30.minutes) do
        mundo.avanca!(agora: Time.current, minutos: 1440)
        Mundo::Avanca.call(mundo, agora: Time.current)
      end
      expect(ana.reload).to have_attributes(exaustao: 0, meios_dias_sem_comer: 6, horas_vividas_sem_descanso: 0)
      expect(virada_do(1).resultado.dig('sobreviventes', ana.id.to_s)).to include('cobra' => false, 'exaustao' => 0)
    end

    it 'voltar com o batimento antes da leitura: a proteção de 5 min reais também não cobra' do
      travel_to(inicio + 30.minutes) do
        mundo.avanca!(agora: Time.current, minutos: 1440)
        conta = Sobreviventes::Necessidades.batimento(
          anterior_ms: Mundo::Relogio.ms(ana.batimento_em), protegido_ms: nil, agora_ms: Mundo::Relogio.ms(Time.current),
        )
        ana.update!(batimento_em: Time.current, protegido_ate: Time.current + 300.seconds)
        expect(conta['voltou']).to be(true)
        Mundo::Avanca.call(mundo, agora: Time.current)
      end
      expect(ana.reload).to have_attributes(exaustao: 0, meios_dias_sem_comer: 6)
    end
  end

  describe 'a ordem e o reprocessar' do
    let!(:bruno) { create(:sobrevivente, vila: vila, user: create(:user), nome: 'Bruno') }

    it 'em ordem de id, cada um com o seu passo a passo na ordem do §4.15; o morto não vira' do
      cid = create(:sobrevivente, vila: vila, user: create(:user), nome: 'Cid')
      cid.update!(pv: 0, morto_em: 100)
      um_dia_online!([bruno, ana], inicio + 60.seconds)

      resultado = virada_do(1).resultado
      expect(resultado['sobreviventes'].keys).to eq([ana.id, bruno.id].map(&:to_s))
      expect(resultado['sobreviventes'][ana.id.to_s]['passos'].map { |p| p['passo'] })
        .to eq(%w[comida agua sono descanso])
    end

    it 'reprocessar a mesma virada dá o mesmo resultado (a fonte selada pela chave do dia)' do
      ana.update!(batimento_em: inicio, meios_dias_sem_comer: 6, agua_ml_hoje: 2000, horas_vividas_sem_descanso: 0)
      bruno.update!(batimento_em: inicio, agua_ml_hoje: 1800)
      # ambos já viveram uma virada: o sono testa
      Mundo::Evento.create!(mundo: mundo, minuto: 240, tipo: 'sino', chave: described_class.chave(vila.id, 0),
                            processado_em: inicio, resultado: { 'sobreviventes' => { ana.id.to_s => {}, bruno.id.to_s => {} } })
      real = inicio + 1.minute
      mundo.avanca!(agora: real, minutos: 1440)
      ana.update!(batimento_em: real)
      bruno.update!(batimento_em: real)

      # o id da rolagem anda com a sequência do banco (o rollback não a volta); o resto é igual
      sem_id = lambda do |x|
        case x
        when Hash then x.except('rolagem_id').transform_values { |v| sem_id.call(v) }
        when Array then x.map { |v| sem_id.call(v) }
        else x
        end
      end
      foto = lambda do
        Mundo::Avanca.call(mundo, agora: real)
        [sem_id.call(virada_do(1).resultado), [ana, bruno].map { |s| s.reload.attributes.except('updated_at') }]
      end
      primeira = nil
      ActiveRecord::Base.transaction(requires_new: true) do
        primeira = foto.call
        raise ActiveRecord::Rollback
      end
      expect(virada_do(1).processado_em).to be_nil
      segunda = foto.call

      expect(segunda).to eq(primeira)
      passos = segunda[0]['sobreviventes'][ana.id.to_s]['passos']
      expect(passos.map { |p| p['passo'] }).to eq(%w[comida agua sono])
      expect(passos[1]['teste']).to include('cd' => 15, 'chave' => "virada_do_dia:sede:sob-#{ana.id}:dia-1")
    end
  end

  describe 'o sono e o descanso' do
    it 'a primeira virada do sobrevivente não soma as horas; a segunda testa o sono (CD 10)' do
      travel_to(inicio + 60.seconds) do
        mundo.avanca!(agora: Time.current, minutos: 1440)
        ana.update!(batimento_em: Time.current, agua_ml_hoje: 3000, comida_g_hoje: 500)
        Mundo::Avanca.call(mundo, agora: Time.current)
      end
      expect(ana.reload).to have_attributes(horas_vividas_sem_descanso: 0, periodos_seguidos: 0, exaustao: 0)

      fila.push(3)
      travel_to(inicio + 120.seconds) do
        mundo.avanca!(agora: Time.current, minutos: 1440)
        ana.update!(batimento_em: Time.current, agua_ml_hoje: 3000, comida_g_hoje: 500)
        Mundo::Avanca.call(mundo, agora: Time.current)
      end
      expect(ana.reload).to have_attributes(periodos_seguidos: 1, exaustao: 1)
      sono = virada_do(2).resultado.dig('sobreviventes', ana.id.to_s, 'passos').find { |p| p['passo'] == 'sono' }
      expect(sono).to include('pede' => true, 'cd' => 10, 'exaustao' => 1)
      expect(sono['teste']).to include('natural' => 3, 'sucesso' => false)
    end

    it 'o descanso que fecha na virada com a dose inteira tira 1 nível e enche os PV' do
      ana.update!(exaustao: 2, pv: 3)
      um_dia_online!([ana], inicio + 60.seconds, comida_g: 500)
      expect(ana.reload).to have_attributes(exaustao: 1, pv: ana.pv_max, deitado_em: nil)
      expect(virada_do(1).resultado.dig('sobreviventes', ana.id.to_s)).to include('descansou' => true,
                                                                                    'dose_inteira' => true)
    end

    it 'levantar depois de atravessar a virada vale a dose do dia em que deitou' do
      ana.update!(exaustao: 2, deitado_em: 1500, comida_g_hoje: 500, agua_ml_hoje: 3000, batimento_em: inicio)
      # deitou às 1h do dia 1 (1500): a virada das 4h (1680) corre com ele deitado há 3 h, grava a dose cheia e zera
      travel_to(inicio + 1.minute) do
        mundo.update!(epoca_em: Time.current, minuto_na_epoca: 1500)
        ana.update!(batimento_em: Time.current)
        mundo.avanca!(agora: Time.current, minutos: 500)
        Mundo::Avanca.call(mundo, agora: Time.current)
        expect(ana.reload).to have_attributes(comida_g_hoje: 0, deitado_em: 1500)

        conta = Sobreviventes::Descanso.levanta!(ana, minuto: mundo.minuto_em(Time.current), mundo: mundo)
        expect(conta).to include('fechou' => true, 'dose_inteira' => true, 'exaustao' => -1)
      end
    end
  end

  describe 'a morte por exaustão' do
    it 'a exaustão 6 mata e marca a volta (o L1.14: a volta corre na mesma leitura, com a exaustão 5)' do
      ana.update!(exaustao: 5, meios_dias_sem_comer: 8)
      um_dia_online!([ana], inicio + 60.seconds)
      expect(virada_do(1).resultado.dig('sobreviventes', ana.id.to_s)).to include('exaustao' => 6, 'morreu' => true)
      retorno = mundo.eventos.find_by!(tipo: 'retorno')
      expect(retorno.dados).to include('sobrevivente_id' => ana.id, 'morto_em' => 1680, 'exaustao' => 6)
    end
  end

  describe 'a telemetria da primeira noite (L1.15)' do
    it 'grava o tut_manha na primeira virada (e a morte/volta quando a exaustão 6 mata)' do
      ana.update!(exaustao: 5, meios_dias_sem_comer: 8)
      um_dia_online!([ana], inicio + 60.seconds)
      expect(VilaTelemetria.where(sobrevivente: ana).order(:id).pluck(:evento)).to eq(%w[tut_morte tut_manha tut_volta])
      expect(VilaTelemetria.find_by!(evento: 'tut_manha').dados).to include('vivo' => false, 'exaustao' => 6)
    end

    it 'a telemetria que falha não derruba a virada' do
      allow(Sobreviventes::Telemetria).to receive(:monta).and_raise(RuntimeError, 'falhou')
      um_dia_online!([ana], inicio + 60.seconds)
      expect(virada_do(1).processado_em).to be_present
      expect(VilaTelemetria.count).to eq(0)
    end
  end
end

RSpec.describe Mundo::Agenda::HoraGelada do
  include ActiveSupport::Testing::TimeHelpers

  let(:inicio) { Time.utc(2026, 10, 9, 12) }
  let(:group)  { create(:group) }
  let!(:mundo) { create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40) }
  let(:vila)   { create(:vila, group: group) }
  let!(:ana)   { create(:sobrevivente, vila: vila, nome: 'Ana', batimento_em: inicio) }
  let!(:anao)  do
    create(:sobrevivente, vila: vila, user: create(:user), nome: 'Dwi', batimento_em: inicio,
                          tracos: { 'deslocamento_ft' => 25, 'resistencias' => ['frio'] })
  end

  let(:fila) { [] }
  before do
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original do |original, lados|
      fila.empty? ? original.call(lados) : fila.shift
    end
  end

  def corre!(minuto, real = inicio + 30.seconds)
    travel_to(real) { Mundo::Avanca.call(mundo, agora: Time.current) }
    mundo.eventos.find_by!(chave: described_class.chave(vila.id, minuto)).resultado
  end

  it 'na GELADA, CON CD 10 por hora; a falha +1; a resistência a frio rola com vantagem' do
    described_class.marca(mundo, vila, minuto: 730, faixa: 'gelada')
    fila.push(5, 4, 15) # Ana: 5 falha; Dwi: 4 e 15 na vantagem, fica o 15
    resultado = corre!(730)
    expect(ana.reload.exaustao).to eq(1)
    expect(anao.reload.exaustao).to eq(0)
    expect(resultado.dig('sobreviventes', anao.id.to_s, 'teste')).to include('natural' => 15, 'vantagem' => 'vantagem')
  end

  it 'na FRIA nada; o molhado esfria uma faixa' do
    ana.update!(molhado_ate: 800)
    described_class.marca(mundo, vila, minuto: 730, faixa: 'fria')
    fila.push(1)
    resultado = corre!(730)
    expect(resultado.dig('sobreviventes', ana.id.to_s)).to include('faixa' => 'gelada', 'molhado' => true, 'exaustao' => 1)
    expect(resultado.dig('sobreviventes', anao.id.to_s)).to include('faixa' => 'fria', 'teste' => nil, 'exaustao' => 0)
  end

  it 'o offline não cobra' do
    described_class.marca(mundo, vila, minuto: 730, faixa: 'gelada')
    resultado = corre!(730, inicio + 10.minutes)
    expect(resultado['sobreviventes'].values.map { |r| r['cobra'] }).to eq([false, false])
    expect([ana.reload.exaustao, anao.reload.exaustao]).to eq([0, 0])
  end

  it 'grava o tut_gelada de cada hora cobrada e o tut_falha do frio quando o teste falha' do
    described_class.marca(mundo, vila, minuto: 730, faixa: 'gelada')
    fila.push(5, 4, 15)
    corre!(730)
    expect(VilaTelemetria.where(sobrevivente: ana).order(:id).pluck(:evento)).to eq(%w[tut_gelada tut_falha])
    expect(VilaTelemetria.find_by!(sobrevivente: ana, evento: 'tut_falha').dados).to include('causa' => 'frio', 'cd' => 10)
    expect(VilaTelemetria.where(sobrevivente: anao).pluck(:evento)).to eq(%w[tut_gelada])
  end

  it 'a faixa desconhecida não se marca' do
    expect { described_class.marca(mundo, vila, minuto: 730, faixa: 'morna') }.to raise_error(ArgumentError)
  end
end
