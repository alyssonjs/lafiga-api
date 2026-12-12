# frozen_string_literal: true

require 'rails_helper'

# As necessidades e a exaustão (L1.11; `sobrevivencia.md` §4.2–§4.6, §4.15, §5 e §7). As regras puras passam pelos
# casos do `config/mundo/sobrevivencia_casos.json` (os mesmos do front, `necessidades.bdd.test.ts`); o descanso grava no
# sobrevivente (`Sobreviventes::Descanso`).
RSpec.describe Sobreviventes::Necessidades do
  casos = JSON.parse(Rails.root.join('config/mundo/sobrevivencia_casos.json').read)
  so_simbolos = ->(h) { h.transform_keys(&:to_sym) }
  n = described_class

  describe 'a exaustão' do
    casos['exaustao'].each do |caso|
      it caso['nome'] do
        e = caso['entrada']
        expect('penalidade_d20' => n.penalidade_d20(e['exaustao']),
               'deslocamento_ft' => n.deslocamento_ft(e['base_ft'], e['exaustao'])).to eq(caso['esperado'])
      end
    end

    casos['prende_exaustao'].each do |caso|
      it caso['nome'] do
        expect(n.prende_exaustao(caso['entrada']['nivel'])).to eq(caso['esperado'])
      end
    end

    casos['salvaguarda'].each do |caso|
      it "a salvaguarda: #{caso['nome']}" do
        expect(n.salvaguarda(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
      end
    end
  end

  describe 'a fome' do
    casos['limite_da_fome'].each do |caso|
      it caso['nome'] do
        expect(n.limite_da_fome(caso['entrada']['con'])).to eq(caso['esperado'])
      end
    end

    casos['comida'].each do |caso|
      it caso['nome'] do
        expect(n.comida(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
      end
    end

    casos['fome_em_sequencia'].each do |caso|
      it caso['nome'] do
        meios = 0
        exaustao = 0
        dias = caso['dias'].map do |dia|
          conta = n.comida(meios_dias: meios, comida_g: dia['comida_g'], con: caso['con'], cobra: dia['cobra'])
          meios = conta['meios_dias']
          exaustao = n.prende_exaustao(exaustao + conta['exaustao'])
          { 'meios_dias' => meios, 'exaustao' => conta['exaustao'] }
        end
        expect(dias).to eq(caso['esperado'])
      end
    end
  end

  describe 'a sede' do
    casos['sede'].each do |caso|
      it caso['nome'] do
        expect(n.sede(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
      end
    end
  end

  describe 'o sono' do
    casos['sono'].each do |caso|
      it caso['nome'] do
        expect(n.sono(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
      end
    end

    casos['horas_da_virada'].each do |caso|
      it caso['nome'] do
        expect(n.horas_da_virada(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
      end
    end
  end

  describe 'o descanso longo' do
    casos['descanso'].each do |caso|
      it caso['nome'] do
        expect(n.descanso_fechou?(**so_simbolos.call(caso['fechou']))).to eq(caso['esperado_fechou'])
      end
    end

    casos['dose_inteira'].each do |caso|
      it "a dose: #{caso['nome']}" do
        expect(n.dose_inteira?(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
      end
    end

    casos['fim_do_descanso'].each do |caso|
      it caso['nome'] do
        expect(n.descanso(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
      end
    end
  end

  describe 'o frio' do
    casos['faixa'].each do |caso|
      it caso['nome'] do
        expect(n.faixa(caso['entrada']['base'], caso['entrada']['correcao'])).to eq(caso['esperado'])
      end
    end

    casos['faixa_do_sobrevivente'].each do |caso|
      it caso['nome'] do
        expect(n.faixa_do_sobrevivente(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
      end
    end

    casos['molhado'].each do |caso|
      it caso['nome'] do
        expect(n.molhado?(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
      end
    end

    casos['vantagem_contra_o_frio'].each do |caso|
      it caso['nome'] do
        expect(n.vantagem_contra_o_frio(caso['entrada']['resistencias'])).to eq(caso['esperado'])
      end
    end

    casos['frio'].each do |caso|
      it caso['nome'] do
        expect(n.frio(**so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
      end
    end

    it 'a faixa desconhecida é um erro' do
      expect { n.faixa('morna') }.to raise_error(ArgumentError)
    end
  end

  describe 'o online' do
    { 'online' => :online?, 'protegido' => :protegido?, 'cobra' => :cobra?, 'batimento' => :batimento }.each do |grupo, f|
      casos[grupo].each do |caso|
        it "#{grupo}: #{caso['nome']}" do
          expect(n.public_send(f, **so_simbolos.call(caso['entrada']))).to eq(caso['esperado'])
        end
      end
    end

    it 'a janela é a mesma do relógio do corpo do L1.14' do
      expect(n::ONLINE_S).to eq(Sobreviventes::Saude::JANELA_ONLINE_S)
    end
  end

  describe 'a próxima virada' do
    casos['proxima_virada'].each do |caso|
      it caso['nome'] do
        expect(n.proxima_virada(caso['entrada']['minuto'])).to eq(caso['esperado'])
      end
    end
  end

  describe 'a virada de um sobrevivente (§4.15)' do
    casos['vira'].each do |caso|
      it caso['nome'] do
        e = caso['entrada']
        rolou = []
        mod = Sobrevivente.modificador(e['estado']['con'])
        rola = lambda do |tipo, cd:, exaustao:|
          rolou << { 'tipo' => tipo, 'cd' => cd }
          n.salvaguarda(naturais: e['naturais'].fetch(tipo), mod: mod, exaustao: exaustao, cd: cd)
        end
        conta = n.vira(e['estado'], cobra: e['cobra'], primeira: e['primeira'], minuto: e['minuto'], rola: rola)

        expect(
          'estado' => conta['estado'].slice(*caso['esperado']['estado'].keys),
          'passos' => conta['passos'].map { |p| p.slice('passo', 'exaustao') },
          'rolou' => rolou, 'dose_inteira' => conta['dose_inteira'], 'descansou' => conta['descansou'],
          'morre' => conta['morre'],
        ).to eq(caso['esperado'])
      end
    end
  end

  describe 'os itens' do
    it 'a ração do catálogo vale a ração inteira; o props manda quando houver' do
      expect(n.comida_do_item_g(api_index: 'racao', props: {})).to eq(500)
      expect(n.comida_do_item_g(api_index: 'fruta', props: { 'comida_g' => 120 })).to eq(120)
      expect(n.comida_do_item_g(api_index: 'graveto', props: {})).to eq(0)
      expect(n.agua_do_item_ml(props: { 'agua_ml' => 1000 })).to eq(1000)
      expect(n.agua_do_item_ml(props: nil)).to eq(0)
    end
  end
end

RSpec.describe Sobreviventes::Descanso do
  let(:group) { create(:group) }
  let(:mundo) { create(:mundo, group: group, epoca_em: Time.utc(2026, 10, 9, 12), minuto_na_epoca: 720, fator: 40) }
  let(:vila)  { create(:vila, group: group) }
  let(:ana)   { create(:sobrevivente, vila: vila, nome: 'Ana') }

  it 'deitar grava o minuto; deitar de novo não reinicia' do
    described_class.deita!(ana, minuto: 1200)
    described_class.deita!(ana, minuto: 1300)
    expect(ana.reload.deitado_em).to eq(1200)
  end

  it 'levantar antes das 8 h interrompe e não conta' do
    ana.update!(deitado_em: 1200, exaustao: 2, comida_g_hoje: 500, agua_ml_hoje: 3000)
    conta = described_class.levanta!(ana, minuto: 1679, mundo: mundo)
    expect(conta).to eq('fechou' => false, 'interrompido' => true)
    expect(ana.reload).to have_attributes(deitado_em: nil, exaustao: 2)
  end

  it 'levantar depois das 8 h com a dose inteira fecha: −1 nível, o sono zerado e os PV cheios' do
    ana.update!(deitado_em: 1500, exaustao: 2, comida_g_hoje: 500, agua_ml_hoje: 3000, horas_vividas_sem_descanso: 20,
                periodos_seguidos: 2, pv: 1)
    conta = described_class.levanta!(ana, minuto: 1980, mundo: mundo)
    expect(conta).to include('fechou' => true, 'dose_inteira' => true, 'exaustao' => -1)
    expect(ana.reload).to have_attributes(deitado_em: nil, exaustao: 1, horas_vividas_sem_descanso: 0,
                                          periodos_seguidos: 0, pv: ana.pv_max)
  end

  it 'levantar sem estar deitado não faz nada' do
    expect(described_class.levanta!(ana, minuto: 1980, mundo: mundo)).to eq('fechou' => false, 'interrompido' => false)
  end
end
