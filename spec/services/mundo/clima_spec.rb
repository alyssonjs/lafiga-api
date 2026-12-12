# frozen_string_literal: true

require 'rails_helper'

# O clima pela semente e pela estação, só a conta (L1.9). Os casos de `config/mundo/clima_casos.json` são os mesmos que
# o front confere em `src/jogo/regras/clima.bdd.test.ts`; aqui também se confere à mão o que eles dizem.
RSpec.describe Mundo::Clima do
  casos = JSON.parse(File.read(Rails.root.join('config/mundo/clima_casos.json')))
  config = JSON.parse(File.read(Rails.root.join('config/mundo/clima.json')))
  outono = { 'de' => 'outono', 'para' => 'inverno', 'passo_da_ponte' => 0 }

  it 'os casos são da versão do clima.json, e a janela e os dados também' do
    expect(casos['versao']).to eq(config['versao'])
    expect(described_class::VERSAO).to eq(config['versao'])
    expect([described_class::INICIO_DA_JANELA, described_class::DURACAO_DA_JANELA]).to eq([240, 1440])
    expect([described_class::EXPRESSAO, described_class::QUANTOS, described_class::LADOS]).to eq(['10d100', 10, 100])
    expect(described_class::DIAS_DA_PONTE).to eq(Mundo::Estacao::DIAS_DA_PONTE)
    expect(config['estacoes'].keys).to eq(Mundo::Relogio::ESTACOES.map(&:to_s))
  end

  describe 'os casos compartilhados' do
    casos['chances'].each do |c|
      it "as chances de #{c['estacao'].values.join(' → ')}" do
        expect(described_class.chances(c['estacao'])).to eq(c['saida'])
      end
    end

    casos['degraus'].each do |c|
      it "o degrau do d100 #{c['dado']} em #{c['minimo']}..#{c['maximo']} de #{c['passo']}" do
        expect(described_class.degrau(c['dado'], c['minimo'], c['maximo'], c['passo'])).to eq(c['saida'])
      end
    end

    casos['tipos'].each do |c|
      it "o tipo de #{c['chuva']} com vento #{c['vento_forte']}" do
        expect(described_class.tipo(c['chuva'], c['vento_forte'])).to eq(c['saida'])
        expect(described_class.para_as_tarefas(chuva: c['chuva'], vento_forte: c['vento_forte']))
          .to eq(casos['tarefas'].find { |t| t.values_at('chuva', 'vento_forte') == c.values_at('chuva', 'vento_forte') }['saida'])
      end
    end

    casos['dias'].each do |c|
      it c['nome'] do
        expect(described_class.do_dia(dia: c['dia'], estacao: c['estacao'], dados: c['dados'], primeira_noite: c['primeira_noite']))
          .to eq(c['saida'])
      end
    end

    it 'a leitura: o vigente vai do início até antes do fim; o próximo é o primeiro que começa depois' do
      eps = casos.dig('leituras', 'episodios')
      casos.dig('leituras', 'casos').each do |c|
        expect([described_class.vigente(eps, c['minuto']), described_class.proximo(eps, c['minuto'])])
          .to eq([c['vigente'], c['proximo']])
      end
    end

    it 'a primeira noite é a primeira cujas 19h ainda não passaram' do
      casos['dia_da_chegada'].each { |c| expect(described_class.dia_da_chegada(c['minuto'])).to eq(c['dia']) }
    end

    it 'o dia do clima vai das 4h às 4h' do
      casos['dia_do_clima'].each do |c|
        expect([described_class.dia_do_clima(c['minuto']), described_class.janela(c['dia'])]).to eq([c['dia'], c['janela']])
      end
    end
  end

  describe 'à mão' do
    it 'todos os dados 1 no outono: duas tempestades de 30 min, a segunda 1 h depois da primeira' do
      clima = described_class.do_dia(dia: 300, estacao: outono, dados: [1] * 10)
      j = 300 * 1440 + 240
      expect(clima['episodios']).to eq([
        { 'inicio' => j, 'fim' => j + 30, 'duracao_min' => 30, 'chuva' => 'forte', 'vento_forte' => true, 'tipo' => 'tempestade' },
        { 'inicio' => j + 90, 'fim' => j + 120, 'duracao_min' => 30, 'chuva' => 'forte', 'vento_forte' => true, 'tipo' => 'tempestade' },
      ])
    end

    it 'a ponte arredonda para baixo, também quando cai (45 → 30 no passo 20: 45 − 7,5 → 37)' do
      expect(described_class.chances('de' => 'verao', 'para' => 'outono', 'passo_da_ponte' => 20))
        .to include('chuva' => 42, 'forte' => 37)
    end

    it 'a primeira noite é uma chuva fraca que começa entre 19h e 21h, sem vento' do
      clima = described_class.do_dia(dia: 240, estacao: outono, dados: [1] * 10, primeira_noite: true)
      expect(clima['episodios']).to eq([{ 'inicio' => 240 * 1440 + 1140, 'fim' => 240 * 1440 + 1380, 'duracao_min' => 240,
                                          'chuva' => 'fraca', 'vento_forte' => false, 'tipo' => 'chuva_fraca' }])
      expect(clima['primeira_noite']).to be(true)
    end

    it 'o modificador das tarefas: neutro no MVP (DD-35); a tempestade é o severo; o coberto não molha' do
      t = described_class.para_as_tarefas(chuva: 'forte', vento_forte: true)
      expect(t).to include('tipo' => 'tempestade', 'severo' => true)
      expect(t['ao_ar_livre']).to eq('mod_cd' => 0, 'rendimento_pct' => 100, 'molha' => true, 'apaga_chama_exposta' => true,
                                     'desvantagem' => %w[percepcao_visao ataque_a_distancia percepcao_audicao],
                                     'desvantagem_no_trabalho' => false)
      expect(t['coberto']).to include('molha' => false, 'apaga_chama_exposta' => false, 'desvantagem' => [])
    end

    it 'os dados fora do 10d100 e o passo fora da ponte são recusados' do
      expect { described_class.do_dia(dia: 1, estacao: outono, dados: [1] * 9) }.to raise_error(ArgumentError, /10 inteiros/)
      expect { described_class.do_dia(dia: 1, estacao: outono, dados: [0] + [1] * 9) }.to raise_error(ArgumentError)
      expect { described_class.chances(outono.merge('passo_da_ponte' => 41)) }.to raise_error(ArgumentError, /passo da ponte/)
    end
  end
end
